// Upload pipeline — one job at a time, strictly sequential: init -> chunk[0..N-1] -> complete
// (flute-cs2 docs/demos/reference.md) to the site's POST /api/v1/demos/upload, through the SteamWorks extension.
// init/complete send a form body, chunks the raw bytes. Every request is signed like GameLink (key id, timestamp,
// fresh nonce, HMAC over the exact body and the path with query), and only an answer the site signed for that
// nonce moves the job on.
//
// Crash recovery: <uuid>.dem + <uuid>.json on disk is a resume candidate. Every map start re-scans the
// demo dir; a successful complete deletes the .dem (the .json stays as a record).

#define SETTLE_SAMPLE 0.25
#define SETTLE_STABLE_SAMPLES 3
#define SETTLE_TIMEOUT_SEC 180
#define HTTP_NET_TIMEOUT_SEC 30
#define HTTP_ABS_TIMEOUT_MS 120000
#define MAX_JSON_BYTES DEMOS_CHUNK_SIZE // read whole on the heap (#pragma dynamic), sent from g_Body
#define HASH_SLICE 4096
// Hashing 2 MiB in SourcePawn takes seconds: it runs a few ms per frame, longer with nobody to notice a hitch,
// and SourceMod stops a script that runs too long in one go.
#define HASH_BUDGET_PLAYERS 0.003
#define HASH_BUDGET_EMPTY 0.05
#define ANSWER_MAX 4096

char g_StageNames[][] = { "init", "chunk", "complete", "done" };
#define StageName(%1) g_StageNames[view_as<int>(%1)]

ArrayList g_Queue;          // uuids; the front one is the running job
StringMap g_Settling;       // uuids whose .dem is still being closed by the engine
bool g_Running;
DemosStage g_Stage;
int g_Chunk;
int g_Retries;
bool g_Waiting;
int g_Total;
int g_Bytes;
int g_LastChunkLen;
int g_JobStarted;
int g_Serial;               // bumps on every job start/finish; stale callbacks and timers are ignored
File g_Src;
char g_Body[DEMOS_CHUNK_SIZE]; // the body of the step being sent: a chunk or a form
int g_BodyLen;
char g_Query[128];
char g_ContentType[48];
Sha256 g_Hash;
int g_HashPos;
int g_HashedStep = -1;      // the step g_BodyHash belongs to, so a retry does not hash 2 MiB again
char g_BodyHash[65];
char g_Nonce[33];           // of the request in flight
int g_NonceSeq;

void Upload_Init()
{
	g_Queue = new ArrayList(ByteCountToCells(24));
	g_Settling = new StringMap();
}

bool SteamReady()
{
	return SteamWorks_IsLoaded();
}

public int SteamWorks_SteamServersConnected()
{
	// Steam HTTP is usable again — pick up anything left over.
	Upload_ScanPending();
	return 0;
}

// ---------------------------------------------------------------------------------------------------------
// Settle: tv_stoprecord goes through the engine's command queue, so the .dem is still open when we stop.
// Queueing then would pin total_size to a stale value; poll until the size stops changing (cs2-demos).
// ---------------------------------------------------------------------------------------------------------

void Upload_WhenClosed(const char[] uuid, bool discard)
{
	g_Settling.SetValue(uuid, true);
	DataPack pack = new DataPack();
	pack.WriteString(uuid);
	pack.WriteCell(discard);
	pack.WriteCell(-1);                           // last size
	pack.WriteCell(0);                            // stable samples
	pack.WriteCell(GetTime() + SETTLE_TIMEOUT_SEC); // deadline
	CreateTimer(SETTLE_SAMPLE, Timer_Settle, pack, TIMER_REPEAT | TIMER_DATA_HNDL_CLOSE);
}

public Action Timer_Settle(Handle timer, DataPack pack)
{
	char uuid[24], dem[PLATFORM_MAX_PATH];
	pack.Reset();
	pack.ReadString(uuid, sizeof(uuid));
	bool discard = pack.ReadCell();
	int last = pack.ReadCell();
	int stable = pack.ReadCell();
	int deadline = pack.ReadCell();

	DemoPath(uuid, ".dem", dem, sizeof(dem));
	int size = FileSize(dem);
	stable = (size > 0 && size == last) ? stable + 1 : 0;
	bool timedOut = GetTime() >= deadline;

	if (stable < SETTLE_STABLE_SAMPLES && !timedOut)
	{
		pack.Reset();
		pack.WriteString(uuid);
		pack.WriteCell(discard);
		pack.WriteCell(size);
		pack.WriteCell(stable);
		pack.WriteCell(deadline);
		return Plugin_Continue;
	}

	g_Settling.Remove(uuid);
	if (discard)
	{
		DeleteFile(dem); // deleting in Recorder_Stop is useless: the engine recreates it after us
		return Plugin_Stop;
	}
	if (size <= 0)
	{
		LogError("demo file missing or empty after stop: %s", dem);
		return Plugin_Stop;
	}
	if (timedOut)
	{
		LogError("demo still growing after %ds — uploading %d bytes as-is", SETTLE_TIMEOUT_SEC, size);
	}
	if (g_Site[0] != 0)
	{
		Upload_Enqueue(uuid);
	}
	return Plugin_Stop;
}

// ---------------------------------------------------------------------------------------------------------
// Queue
// ---------------------------------------------------------------------------------------------------------

void Upload_Enqueue(const char[] uuid)
{
	if (g_Queue.FindString(uuid) != -1)
	{
		return;
	}
	if (g_Queue.Length >= DEMOS_QUEUE_HARD_CAP)
	{
		LogError("upload queue at hard cap (%d) — job uuid=%s queued anyway, demos dir may bloat", DEMOS_QUEUE_HARD_CAP, uuid);
	}
	else if (g_Queue.Length >= DEMOS_QUEUE_WARN)
	{
		LogMessage("upload backlog: %d jobs queued", g_Queue.Length + 1);
	}
	g_Queue.PushString(uuid);
	Pump();
}

void Pump()
{
	if (g_Running || g_Queue.Length == 0)
	{
		return;
	}
	g_Running = true;
	g_JobStarted = GetTime();
	Job_Start();
}

void Job_Uuid(char[] uuid, int maxlen)
{
	g_Queue.GetString(0, uuid, maxlen);
}

void Job_Finish(bool ok)
{
	char uuid[24], dem[PLATFORM_MAX_PATH];
	g_Serial++;
	delete g_Src;
	if (g_Queue.Length > 0)
	{
		Job_Uuid(uuid, sizeof(uuid));
		if (ok)
		{
			DemoPath(uuid, ".dem", dem, sizeof(dem));
			DeleteFile(dem); // the .json stays as the historical record
			LogMessage("upload OK uuid=%s bytes=%d in %ds (chunks=%d)", uuid, g_Bytes, GetTime() - g_JobStarted, g_Chunk);
		}
		g_Queue.Erase(0);
	}
	g_Running = false;
	g_HashedStep = -1;
	g_Stage = Stage_Init;
	g_Chunk = 0;
	g_Retries = 0;
	g_Waiting = false;
	g_Bytes = 0;
	g_Total = 0;
	Pump();
}

// Terminal: the job leaves the queue, the .dem stays on disk for the next scan (next map / reload).
void Job_Fail(const char[] why)
{
	char uuid[24];
	if (g_Queue.Length > 0)
	{
		Job_Uuid(uuid, sizeof(uuid));
	}
	LogError("upload aborted (%s) uuid=%s after %d retries", why, uuid, g_Retries);
	Job_Finish(false);
}

void Job_Start()
{
	char uuid[24], dem[PLATFORM_MAX_PATH];
	g_Serial++;
	Job_Uuid(uuid, sizeof(uuid));
	if (!SteamReady())
	{
		Job_Fail("steam http not ready");
		return;
	}
	DemoPath(uuid, ".dem", dem, sizeof(dem));
	g_Total = FileSize(dem);
	if (g_Total <= 0)
	{
		Job_Fail("demo file empty");
		return;
	}
	g_Src = OpenFile(dem, "rb");
	if (g_Src == null)
	{
		Job_Fail("open demo file");
		return;
	}
	g_Stage = Stage_Init;
	g_Retries = 0;
	g_Chunk = 0;
	g_Bytes = 0;
	g_HashedStep = -1;
	Job_RunStep();
}

void Job_RunStep()
{
	g_Waiting = false;
	switch (g_Stage)
	{
		case Stage_Init: Step_Init();
		case Stage_Chunk: Step_Chunk();
		case Stage_Complete: Step_Complete();
	}
}

// Hashes g_Body (unless this step's hash is already known), then signs and sends it.
void Sign_Begin(const char[] contentType)
{
	strcopy(g_ContentType, sizeof(g_ContentType), contentType);
	int step = view_as<int>(g_Stage) * 100000 + g_Chunk;
	if (step == g_HashedStep)
	{
		Sign_Send();
		return;
	}
	g_HashedStep = -1;
	g_Hash.Init();
	g_HashPos = 0;
	Hash_Slice(step);
}

void Hash_Slice(int step)
{
	float until = GetEngineTime() + (HumansOnline() ? HASH_BUDGET_PLAYERS : HASH_BUDGET_EMPTY);
	while (g_HashPos < g_BodyLen)
	{
		int n = g_BodyLen - g_HashPos < HASH_SLICE ? g_BodyLen - g_HashPos : HASH_SLICE;
		g_Hash.Chars(g_Body, g_HashPos, n);
		g_HashPos += n;
		if (GetEngineTime() >= until)
		{
			break;
		}
	}
	if (g_HashPos < g_BodyLen)
	{
		DataPack pack = new DataPack();
		pack.WriteCell(g_Serial);
		pack.WriteCell(step);
		RequestFrame(Frame_Hash, pack);
		return;
	}
	int digest[32];
	g_Hash.Final(digest);
	BytesToHex(digest, 32, g_BodyHash);
	g_HashedStep = step;
	Sign_Send();
}

bool HumansOnline()
{
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsRealPlayer(client))
		{
			return true;
		}
	}
	return false;
}

public void Frame_Hash(DataPack pack)
{
	pack.Reset();
	int serial = pack.ReadCell();
	int step = pack.ReadCell();
	delete pack;
	if (serial == g_Serial && g_Running)
	{
		Hash_Slice(step);
	}
}

// Timestamp and nonce are taken here, after hashing, so a slow hash never pushes the request out of the ±60 s window.
void Sign_Send()
{
	char url[1024], target[512], ts[24], message[704], signature[65];
	Format(url, sizeof(url), "%s%s%s", g_Site, DEMOS_API, g_Query);
	Demos_UrlPath(g_Site, target, sizeof(target));
	Format(target, sizeof(target), "%s%s%s", target, DEMOS_API, g_Query);
	FormatEx(ts, sizeof(ts), "%d%03d", GetTime(), RoundToFloor(FloatFraction(GetEngineTime()) * 1000.0) % 1000);
	FormatEx(g_Nonce, sizeof(g_Nonce), "%08x%08x%08x%08x", GetURandomInt(), GetURandomInt(), GetTime(), ++g_NonceSeq);
	RequestMessage(ts, "POST", target, g_BodyHash, g_Nonce, message, sizeof(message));
	HmacSha256Hex(g_Key, message, signature);

	Handle req = SteamWorks_CreateHTTPRequest(k_EHTTPMethodPOST, url);
	if (req == null)
	{
		ScheduleRetry(StageName(g_Stage), 0);
		return;
	}
	SteamWorks_SetHTTPRequestNetworkActivityTimeout(req, HTTP_NET_TIMEOUT_SEC);
	SteamWorks_SetHTTPRequestAbsoluteTimeoutMS(req, HTTP_ABS_TIMEOUT_MS);
	SteamWorks_SetHTTPRequestHeaderValue(req, "X-Flute-Key", g_KeyId);
	SteamWorks_SetHTTPRequestHeaderValue(req, "X-Flute-Timestamp", ts);
	SteamWorks_SetHTTPRequestHeaderValue(req, "X-Flute-Nonce", g_Nonce);
	char header[72];
	FormatEx(header, sizeof(header), "sha256=%s", signature);
	SteamWorks_SetHTTPRequestHeaderValue(req, "X-Flute-Signature", header);
	SteamWorks_SetHTTPRequestHeaderValue(req, "Accept", "application/json");
	SteamWorks_SetHTTPRequestRawPostBody(req, g_ContentType, g_Body, g_BodyLen);
	SteamWorks_SetHTTPRequestContextValue(req, g_Serial);
	SteamWorks_SetHTTPCallbacks(req, OnHttpDone);
	if (!SteamWorks_SendHTTPRequest(req))
	{
		delete req;
		ScheduleRetry(StageName(g_Stage), 0);
	}
}

void Step_Init()
{
	char uuid[24], json[PLATFORM_MAX_PATH], total[16];
	Job_Uuid(uuid, sizeof(uuid));
	DemoPath(uuid, ".json", json, sizeof(json));
	int size = FileSize(json);
	if (size <= 0)
	{
		Job_Fail("metadata missing");
		return;
	}
	if (size > MAX_JSON_BYTES)
	{
		Job_Fail("metadata too large");
		return;
	}
	File f = OpenFile(json, "rb");
	if (f == null)
	{
		Job_Fail("open metadata");
		return;
	}
	char[] meta = new char[size + 1];
	int n = f.ReadString(meta, size + 1, size);
	delete f;
	meta[n < 0 ? 0 : n] = 0;

	IntToString(g_Total, total, sizeof(total));
	int len = Demos_FormField(g_Body, 0, sizeof(g_Body), "upload_id", uuid);
	len = Demos_FormField(g_Body, len, sizeof(g_Body), "json_data", meta);
	len = Demos_FormField(g_Body, len, sizeof(g_Body), "total_size", total);
	if (len < 0)
	{
		Job_Fail("metadata too large");
		return;
	}
	g_BodyLen = len;
	strcopy(g_Query, sizeof(g_Query), "?action=init");
	Sign_Begin("application/x-www-form-urlencoded");
}

void Step_Chunk()
{
	char uuid[24];
	// Seek to the chunk we owe: a retry re-reads the same bytes.
	if (!g_Src.Seek(g_Chunk * DEMOS_CHUNK_SIZE, SEEK_SET))
	{
		Job_Fail("seek demo");
		return;
	}
	// Chunk count comes from total_size announced in init, so complete's total_chunks always matches it.
	if (g_Chunk >= Demos_ChunkCount(g_Total))
	{
		g_Stage = Stage_Complete;
		g_Retries = 0;
		Step_Complete();
		return;
	}
	int want = Demos_ChunkLength(g_Total, g_Chunk);
	int n = g_Src.ReadString(g_Body, sizeof(g_Body), want);
	if (n != want)
	{
		Job_Fail("short read on demo file");
		return;
	}
	g_BodyLen = n;
	g_LastChunkLen = n;
	Job_Uuid(uuid, sizeof(uuid));
	Format(g_Query, sizeof(g_Query), "?action=chunk&upload_id=%s&chunk=%d", uuid, g_Chunk);
	Sign_Begin("application/octet-stream");
}

void Step_Complete()
{
	char uuid[24], chunks[16];
	Job_Uuid(uuid, sizeof(uuid));
	IntToString(g_Chunk, chunks, sizeof(chunks));
	int len = Demos_FormField(g_Body, 0, sizeof(g_Body), "upload_id", uuid);
	g_BodyLen = Demos_FormField(g_Body, len, sizeof(g_Body), "total_chunks", chunks);
	strcopy(g_Query, sizeof(g_Query), "?action=complete");
	Sign_Begin("application/x-www-form-urlencoded");
}

// The inner body of the site's answer once its signature for g_Nonce checks out; false for anything else.
bool OpenSignedAnswer(Handle req, int status, char[] inner, int maxlen)
{
	char answer[ANSWER_MAX], given[80], want[72];
	int size;
	if (!SteamWorks_GetHTTPResponseBodySize(req, size) || size <= 0 || size >= sizeof(answer)
		|| !SteamWorks_GetHTTPResponseBodyData(req, answer, size))
	{
		return false;
	}
	answer[size] = 0;
	if (!Demos_ReadSignedAnswer(answer, inner, maxlen, given, sizeof(given)))
	{
		return false;
	}
	AnswerSignature(g_Key, g_Nonce, status, inner, want);
	return SameString(given, want);
}

public void OnHttpDone(Handle req, bool failure, bool successful, EHTTPStatusCode statusCode, any serial)
{
	if (serial != g_Serial || !g_Running)
	{
		delete req;
		return; // a finished/restarted job's late answer
	}
	int status = (failure || !successful) ? 0 : view_as<int>(statusCode);
	char inner[ANSWER_MAX];
	bool signed = status != 0 && OpenSignedAnswer(req, status, inner, sizeof(inner));
	delete req;
	char why[ANSWER_MAX + 64];
	if (!signed)
	{
		// Nothing proves the site wrote it, so nothing in it counts. A bare 401 is how the site answers a key id it
		// does not know; anything else unsigned is treated as a network error.
		if (status == 401)
		{
			Job_Fail("http=401: the site refused the key id — check demos_token");
			return;
		}
		ScheduleRetry(status == 0 ? StageName(g_Stage) : "answer not signed by the site", status);
		return;
	}
	if (!Demos_IsSuccessStatus(status) || !Demos_JsonIsOk(inner))
	{
		// A signed 4xx is terminal (auth/protocol error); 429 and 5xx retry with backoff.
		if (Demos_IsTransientStatus(status))
		{
			ScheduleRetry(StageName(g_Stage), status);
			return;
		}
		Format(why, sizeof(why), "%s http=%d %s", StageName(g_Stage), status, inner);
		Job_Fail(why);
		return;
	}

	switch (g_Stage)
	{
		case Stage_Init:
		{
			g_Stage = Stage_Chunk;
			g_Retries = 0;
			Step_Chunk();
		}
		case Stage_Chunk:
		{
			g_Bytes += g_LastChunkLen;
			g_Chunk++;
			g_Retries = 0;
			Step_Chunk();
		}
		case Stage_Complete:
		{
			g_Stage = Stage_Done;
			Job_Finish(true);
		}
	}
}

void ScheduleRetry(const char[] why, int status)
{
	char uuid[24];
	Job_Uuid(uuid, sizeof(uuid));
	int delay = Demos_OnTransientFailure(g_Stage, g_Chunk, g_Retries);
	if (g_Stage == Stage_Init)
	{
		g_Bytes = 0;
	}
	if (delay == DEMOS_RETRY_PARK_SEC)
	{
		LogError("upload still failing; parking for %ds (%s, http=%d) uuid=%s stage=%s", delay, why, status, uuid, StageName(g_Stage));
	}
	else
	{
		LogError("upload retry %d/%d in %ds (%s, http=%d) uuid=%s stage=%s", g_Retries, DEMOS_MAX_RETRIES, delay, why, status, uuid, StageName(g_Stage));
	}
	g_Waiting = true;
	CreateTimer(float(delay), Timer_Retry, g_Serial);
}

public Action Timer_Retry(Handle timer, any serial)
{
	if (serial == g_Serial && g_Running && g_Waiting)
	{
		Job_RunStep();
	}
	return Plugin_Stop;
}


// ---------------------------------------------------------------------------------------------------------
// Crash recovery
// ---------------------------------------------------------------------------------------------------------

void Upload_ScanPending()
{
	if (g_Site[0] == 0 || !SteamReady())
	{
		return;
	}
	DirectoryListing dir = OpenDirectory(g_Dir);
	if (dir == null)
	{
		return;
	}
	char name[PLATFORM_MAX_PATH], uuid[24], dem[PLATFORM_MAX_PATH], json[PLATFORM_MAX_PATH], rounds[PLATFORM_MAX_PATH];
	FileType type;
	int resumed = 0, dropped = 0;
	bool dummy;
	while (dir.GetNext(name, sizeof(name), type))
	{
		if (type != FileType_File || !Demos_ParseUuidFile(name, ".dem", uuid, sizeof(uuid)))
		{
			continue;
		}
		if ((g_Recording && StrEqual(uuid, g_Uuid)) || g_Settling.GetValue(uuid, dummy) || g_Queue.FindString(uuid) != -1)
		{
			continue; // live recording, closing, or already queued
		}
		DemoPath(uuid, ".dem", dem, sizeof(dem));
		DemoPath(uuid, ".json", json, sizeof(json));
		DemoPath(uuid, ".rounds", rounds, sizeof(rounds));
		DeleteFile(rounds); // crash leftover; the .json snapshot already holds the finished rounds

		// .dem without .json: dropped as empty, or cut before the first metadata snapshot. Nothing to
		// resume with, and on an idle server such files grow for hours.
		if (!FileExists(json))
		{
			DeleteFile(dem);
			dropped++;
			continue;
		}
		if (!JsonFileHasParticipants(json))
		{
			DeleteFile(dem);
			DeleteFile(json);
			dropped++;
			continue;
		}
		Upload_Enqueue(uuid);
		resumed++;
	}
	delete dir;
	if (resumed > 0)
	{
		LogMessage("resumed %d pending upload(s)", resumed);
	}
	if (dropped > 0)
	{
		LogMessage("removed %d orphaned demo file(s) with no metadata or no players", dropped);
	}
}

bool JsonFileHasParticipants(const char[] path)
{
	int size = FileSize(path);
	if (size <= 0 || size > MAX_JSON_BYTES)
	{
		return true; // cannot judge — never throw a demo away on a guess
	}
	File f = OpenFile(path, "rb");
	if (f == null)
	{
		return true;
	}
	char[] body = new char[size + 1];
	int n = f.ReadString(body, size + 1, size);
	delete f;
	body[n < 0 ? 0 : n] = 0;
	return Demos_JsonHasParticipants(body);
}

void Upload_PrintStatus()
{
	char uuid[24];
	PrintToServer("[Demos] queue=%d running=%d steam_ready=%d voice_capture=%d url=%s",
		g_Queue.Length, g_Running, SteamReady(), g_cvVoice.BoolValue, g_Site[0] ? g_Site : "(disabled)");
	for (int i = 0; i < g_Queue.Length; i++)
	{
		g_Queue.GetString(i, uuid, sizeof(uuid));
		if (i == 0 && g_Running)
		{
			PrintToServer("  uuid=%s stage=%s chunk=%d retries=%d waiting=%d bytes=%d/%d",
				uuid, StageName(g_Stage), g_Chunk, g_Retries, g_Waiting, g_Bytes, g_Total);
		}
		else
		{
			PrintToServer("  uuid=%s stage=init chunk=0 retries=0 waiting=0 bytes=0/0", uuid);
		}
	}
	if (g_Recording)
	{
		PrintToServer("  recording uuid=%s map=%s rounds=%d participants=%d", g_Uuid, g_Map, g_RoundsWritten, g_Participants.Length);
	}
}
