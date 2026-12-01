// Recording lifecycle and per-match metadata (flute-cs2 docs/demos/reference.md, "Metadata schema").
//
// Memory stays small on long matches: finished rounds are appended to <uuid>.rounds as JSON text, and
// <uuid>.json is re-assembled from that file (streamed, .tmp + rename) at every round start and at stop.

#define EVENT_BLOCK 1536
#define STAT_KILLS 0
#define STAT_DEATHS 1
#define STAT_ASSISTS 2
#define STAT_DAMAGE 3
#define STAT_HS 4
#define STAT_COUNT 5
#define PARTICIPANT_REFRESH_SEC 2

enum struct Participant
{
	char steamid[24];
	char name[MAX_NAME_LENGTH];
	int slot;
	char team[4];
	int first;
	int last;
}

bool g_Recording;
char g_Uuid[24];
char g_Map[PLATFORM_MAX_PATH];
char g_FastDL[256];
int g_MapSize;
int g_MapRead;
int g_MapCrc;
File g_MapFile;
int g_StartTime;
int g_UuidCounter;
int g_RoundsWritten;
bool g_TvWarned;
char g_MatchId[65];
bool g_MatchIdRetried;

ArrayList g_Events;        // finished JSON objects of this round (player_death)
ArrayList g_Chat;          // finished JSON objects of this round (chat)
bool g_RoundEnded;
int g_RoundNum;
bool g_RoundWarmup;
char g_RoundWinner[4];

StringMap g_Stats;         // steamid64 -> int[STAT_COUNT], since recording start
ArrayList g_Participants;
int g_LastSeen[MAXPLAYERS + 1];

void Meta_Init()
{
	g_Events = new ArrayList(ByteCountToCells(EVENT_BLOCK));
	g_Chat = new ArrayList(ByteCountToCells(EVENT_BLOCK));
	g_Stats = new StringMap();
	g_Participants = new ArrayList(sizeof(Participant));
	g_UuidCounter = GetURandomInt() % 1000000; // fewer collisions between servers sharing one backend

	// Round/match events differ per game; HookEventEx skips the ones this game does not have.
	HookEventEx("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEventEx("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEventEx("dod_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEventEx("round_end", Event_RoundEnd);
	HookEventEx("teamplay_round_win", Event_RoundEnd);
	HookEventEx("dod_round_win", Event_RoundEnd);
	HookEventEx("warmup_end", Event_WarmupEnd, EventHookMode_PostNoCopy);
	HookEventEx("cs_win_panel_match", Event_MatchEnd, EventHookMode_PostNoCopy);
	HookEventEx("teamplay_game_over", Event_MatchEnd, EventHookMode_PostNoCopy);
	HookEventEx("tf_game_over", Event_MatchEnd, EventHookMode_PostNoCopy);
	HookEventEx("dod_game_over", Event_MatchEnd, EventHookMode_PostNoCopy);
	HookEvent("player_death", Event_PlayerDeath);
	HookEvent("player_hurt", Event_PlayerHurt);

	AddCommandListener(Cmd_TvRecord, "tv_record");
	AddCommandListener(Cmd_TvStopRecord, "tv_stoprecord");
	AddCommandListener(Cmd_MapChange, "changelevel");
	AddCommandListener(Cmd_MapChange, "map");
}

// SourceTV defaults the recorder relies on. tv_enable only takes effect on the next map load in Source 1.
void Meta_ApplySourceTVConfig()
{
	ServerCommand("tv_enable 1");
	if (g_cvVoice.BoolValue)
	{
		ServerCommand("tv_relayvoice 1");
		ServerCommand("tv_transmitall 1");
	}
}

int FindSourceTV()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsClientSourceTV(i))
		{
			return i;
		}
	}
	return 0;
}

bool IsRealPlayer(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client)
		&& !IsClientSourceTV(client) && !IsClientReplay(client);
}

void SteamId64(int client, char[] out, int maxlen)
{
	if (!IsRealPlayer(client) || !GetClientAuthId(client, AuthId_SteamID64, out, maxlen, true))
	{
		strcopy(out, maxlen, "0");
	}
}

void TeamName(int client, char[] out, int maxlen)
{
	int team = GetClientTeam(client);
	strcopy(out, maxlen, team == 2 ? "T" : (team == 3 ? "CT" : ""));
}

// Where the site's platform can fetch a custom map to draw its radar: sv_downloadurl with the map file's size and
// crc32. The crc is read a slice per tick, so a big map does not stall the server. A Workshop map comes from Steam.
void MapSource_Begin()
{
	delete g_MapFile;
	g_FastDL[0] = 0;
	g_MapSize = 0;
	g_MapRead = 0;
	g_MapCrc = 0;
	ConVar url = FindConVar("sv_downloadurl");
	if (url == null || StrContains(g_Map, "workshop/") == 0)
	{
		return;
	}
	url.GetString(g_FastDL, sizeof(g_FastDL));
	TrimString(g_FastDL);
	if (StrContains(g_FastDL, "http://") != 0 && StrContains(g_FastDL, "https://") != 0)
	{
		g_FastDL[0] = 0;
		return;
	}
	char path[PLATFORM_MAX_PATH];
	Format(path, sizeof(path), "maps/%s.bsp", g_Map);
	g_MapSize = FileSize(path);
	g_MapFile = g_MapSize > 0 ? OpenFile(path, "rb") : null;
	if (g_MapFile != null)
	{
		CreateTimer(0.1, Timer_MapCrc, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	}
}

public Action Timer_MapCrc(Handle timer)
{
	static int buf[16384];
	if (g_MapFile == null)
	{
		return Plugin_Stop;
	}
	for (int i = 0; i < 32; i++)
	{
		int n = g_MapFile.Read(buf, sizeof(buf), 1);
		if (n <= 0)
		{
			delete g_MapFile;
			return Plugin_Stop;
		}
		g_MapCrc = Demos_Crc32(g_MapCrc, buf, n);
		g_MapRead += n;
	}
	return Plugin_Continue;
}

// "\"escaped\"" into out.
void JsonQuote(const char[] value, char[] out, int maxlen)
{
	out[0] = '"';
	int len = 1 + Demos_JsonEscape(value, out[1], maxlen - 2);
	out[len] = '"';
	out[len + 1] = 0;
}

// {"name":"...","steamid64":"..."}
void PlayerRef(int client, char[] out, int maxlen)
{
	char name[MAX_NAME_LENGTH], qname[MAX_NAME_LENGTH * 2], steam[24];
	if (client > 0 && client <= MaxClients && IsClientInGame(client))
	{
		GetClientName(client, name, sizeof(name));
	}
	SteamId64(client, steam, sizeof(steam));
	JsonQuote(name, qname, sizeof(qname));
	Format(out, maxlen, "{\"name\":%s,\"steamid64\":\"%s\"}", qname, steam);
}

void RememberParticipant(int client, bool force)
{
	if (!g_Recording || !IsRealPlayer(client))
	{
		return;
	}
	int now = GetTime();
	if (!force && now - g_LastSeen[client] < PARTICIPANT_REFRESH_SEC)
	{
		return;
	}
	g_LastSeen[client] = now;

	Participant p;
	SteamId64(client, p.steamid, sizeof(p.steamid));
	if (StrEqual(p.steamid, "0"))
	{
		return; // not authenticated yet; the next refresh picks the player up
	}
	GetClientName(client, p.name, sizeof(p.name));
	TeamName(client, p.team, sizeof(p.team));
	p.slot = client - 1; // engine player slot, as in CS2 (entity index - 1)
	p.last = now;

	Participant old;
	for (int i = 0; i < g_Participants.Length; i++)
	{
		g_Participants.GetArray(i, old);
		if (StrEqual(old.steamid, p.steamid))
		{
			p.first = old.first;
			g_Participants.SetArray(i, p);
			return;
		}
	}
	p.first = now;
	g_Participants.PushArray(p);
}

void CaptureParticipants()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		RememberParticipant(i, true);
	}
}

// SourceTV hears every real player while we record, the Source 1 twin of the CS2 SetClientListening hook.
void SetTVListen(int client, bool on)
{
	int tv = FindSourceTV();
	if (tv == 0 || !IsRealPlayer(client))
	{
		return;
	}
	SetListenOverride(tv, client, on ? Listen_Yes : Listen_Default);
}

void SetTVListenAll(bool on)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		SetTVListen(i, on);
	}
}

public void OnClientPutInServer(int client)
{
	if (g_Recording && g_cvVoice.BoolValue)
	{
		SetTVListen(client, true);
	}
}

public void OnClientPostAdminCheck(int client)
{
	RememberParticipant(client, true);
}

public void OnClientSpeaking(int client)
{
	RememberParticipant(client, false);
}

void AddStat(int client, int stat, int amount)
{
	if (!g_Recording || !IsRealPlayer(client))
	{
		return;
	}
	char steam[24];
	SteamId64(client, steam, sizeof(steam));
	if (StrEqual(steam, "0"))
	{
		return;
	}
	int stats[STAT_COUNT];
	g_Stats.GetArray(steam, stats, sizeof(stats));
	stats[stat] += amount;
	g_Stats.SetArray(steam, stats, sizeof(stats));
}

// ---------------------------------------------------------------------------------------------------------
// Start / stop
// ---------------------------------------------------------------------------------------------------------

// Taken when the recording starts and kept with it: by the time an upload finishes or is recovered on the
// next map, the link plugin already holds the next match's id.
void FetchMatchId()
{
	g_MatchId[0] = 0;
	if (GetFeatureStatus(FeatureType_Native, "FluteConnect_GetMatchId") == FeatureStatus_Available
		&& !FluteConnect_GetMatchId(g_MatchId, sizeof(g_MatchId)))
	{
		g_MatchId[0] = 0;
	}
}

void DemoPath(const char[] uuid, const char[] ext, char[] out, int maxlen)
{
	Format(out, maxlen, "%s/%s%s", g_Dir, uuid, ext);
}

// tv_record without arguments = a managed recording (flute-cs2 docs/demos/README.md, "Commands"); with arguments the engine
// handles it and the metadata pipeline stays out of the way.
public Action Cmd_TvRecord(int client, const char[] command, int argc)
{
	if (argc > 0)
	{
		return Plugin_Continue;
	}
	if (g_Recording)
	{
		PrintToServer("[Demos] Demo recording already in progress.");
		return Plugin_Handled;
	}
	if (FindSourceTV() == 0)
	{
		if (!g_TvWarned)
		{
			LogError("SourceTV is not active — set tv_enable 1 and change the map; recording skipped");
			g_TvWarned = true; // once per map, round_start retries every round
		}
		return Plugin_Handled;
	}
	if (!EnsureDemoDir())
	{
		PrintToServer("[Demos] demo directory unavailable — recording aborted.");
		return Plugin_Handled;
	}
	Meta_ApplySourceTVConfig();

	Demos_FormatUuid(GetTime(), ++g_UuidCounter, g_Uuid, sizeof(g_Uuid));
	GetCurrentMap(g_Map, sizeof(g_Map));
	MapSource_Begin();
	g_StartTime = GetTime();
	FetchMatchId();
	g_MatchIdRetried = false;
	g_RoundsWritten = 0;
	g_RoundEnded = false;
	g_Events.Clear();
	g_Chat.Clear();
	g_Stats.Clear();
	g_Participants.Clear();
	for (int i = 0; i <= MaxClients; i++)
	{
		g_LastSeen[i] = 0;
	}
	g_Recording = true;

	char rounds[PLATFORM_MAX_PATH];
	DemoPath(g_Uuid, ".rounds", rounds, sizeof(rounds));
	DeleteFile(rounds);
	CaptureParticipants();
	if (g_cvVoice.BoolValue)
	{
		SetTVListenAll(true);
	}

	// tv_record takes a path relative to the game folder; BuildPath(Path_SM) is relative to it as well.
	PrintToServer("[Demos] Starting demo recording %s", g_Uuid);
	ServerCommand("tv_record \"%s/%s.dem\"", g_Dir, g_Uuid);

	// resumable from this moment on, even if the server never reaches stop
	Meta_WriteJson(false);
	return Plugin_Handled;
}

public Action Cmd_TvStopRecord(int client, const char[] command, int argc)
{
	if (g_Recording)
	{
		PrintToServer("[Demos] Stopping demo recording...");
		Recorder_Stop();
	}
	return Plugin_Continue; // let the engine actually stop SourceTV
}

public Action Cmd_MapChange(int client, const char[] command, int argc)
{
	if (g_Recording)
	{
		ServerCommand("tv_stoprecord");
		Recorder_Stop();
	}
	return Plugin_Continue;
}

public void OnMapEnd()
{
	g_TvWarned = false;
	if (g_Recording)
	{
		ServerCommand("tv_stoprecord");
		Recorder_Stop();
	}
}

void Recorder_Stop()
{
	if (!g_Recording)
	{
		return;
	}
	CaptureParticipants();
	FlushRound();
	if (g_cvVoice.BoolValue)
	{
		SetTVListenAll(false);
	}

	char json[PLATFORM_MAX_PATH], dem[PLATFORM_MAX_PATH], rounds[PLATFORM_MAX_PATH];
	DemoPath(g_Uuid, ".json", json, sizeof(json));
	DemoPath(g_Uuid, ".dem", dem, sizeof(dem));
	DemoPath(g_Uuid, ".rounds", rounds, sizeof(rounds));

	// An idle server fires round_start and then records an empty server for hours. No real player in the
	// participant list = nothing worth keeping (same rule as cs2-demos, here independent of voice capture).
	if (g_Participants.Length == 0)
	{
		PrintToServer("[Demos] discarding %s — no players connected during the recording", g_Uuid);
		g_Recording = false;
		DeleteFile(json);
		DeleteFile(rounds);
		Upload_WhenClosed(g_Uuid, true);
		return;
	}

	bool written = Meta_WriteJson(true);
	g_Recording = false;
	DeleteFile(rounds);
	if (!written)
	{
		LogError("failed to write %s", json);
	}

	if (g_Site[0] == 0)
	{
		LogMessage("upload skipped (URL not configured) — kept %s and .dem on disk", json);
	}
	else
	{
		Upload_WhenClosed(g_Uuid, false); // queued once the engine has actually finished writing the .dem
	}
}

// ---------------------------------------------------------------------------------------------------------
// Rounds
// ---------------------------------------------------------------------------------------------------------

void WriteRaw(File f, const char[] s)
{
	f.WriteString(s, false);
}

void WritePlayersSnapshot(File f)
{
	char ref[256], team[4], steam[24], buf[512];
	int stats[STAT_COUNT];
	bool first = true;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsRealPlayer(i))
		{
			continue;
		}
		TeamName(i, team, sizeof(team));
		if (team[0] == 0)
		{
			continue; // spectators / unassigned
		}
		SteamId64(i, steam, sizeof(steam));
		for (int s = 0; s < STAT_COUNT; s++)
		{
			stats[s] = 0;
		}
		g_Stats.GetArray(steam, stats, sizeof(stats));
		PlayerRef(i, ref, sizeof(ref));
		ref[strlen(ref) - 1] = 0; // reopen the object: {"name":..,"steamid64":..
		Format(buf, sizeof(buf), "%s%s,\"team\":\"%s\",\"data\":{\"kills\":%d,\"deaths\":%d,\"assists\":%d,\"damage\":%d,\"headshot_kills\":%d}}",
			first ? "" : ",", ref, team, stats[STAT_KILLS], stats[STAT_DEATHS], stats[STAT_ASSISTS], stats[STAT_DAMAGE], stats[STAT_HS]);
		WriteRaw(f, buf);
		first = false;
		RememberParticipant(i, false);
	}
}

void WriteList(File f, ArrayList list)
{
	char item[EVENT_BLOCK];
	for (int i = 0; i < list.Length; i++)
	{
		if (i > 0)
		{
			WriteRaw(f, ",");
		}
		list.GetString(i, item, sizeof(item));
		WriteRaw(f, item);
	}
}

// cs2-demos appends a round only when it has events; a round with chat but no kills is kept here too.
void FlushRound()
{
	if (g_Events.Length == 0 && g_Chat.Length == 0)
	{
		return;
	}
	char path[PLATFORM_MAX_PATH], buf[256];
	DemoPath(g_Uuid, ".rounds", path, sizeof(path));
	File f = OpenFile(path, "ab");
	if (f == null)
	{
		LogError("cannot append to %s", path);
		return;
	}
	WriteRaw(f, g_RoundsWritten > 0 ? ",{" : "{");
	if (g_RoundEnded)
	{
		Format(buf, sizeof(buf), "\"round_num\":%d,\"warmup\":%s,\"winner\":\"%s\",", g_RoundNum, g_RoundWarmup ? "true" : "false", g_RoundWinner);
		WriteRaw(f, buf);
	}
	Format(buf, sizeof(buf), "\"time\":%d", GetTime());
	WriteRaw(f, buf);
	if (g_Events.Length > 0)
	{
		WriteRaw(f, ",\"events\":[");
		WriteList(f, g_Events);
		WriteRaw(f, "]");
	}
	if (g_Chat.Length > 0)
	{
		WriteRaw(f, ",\"chat\":[");
		WriteList(f, g_Chat);
		WriteRaw(f, "]");
	}
	WriteRaw(f, ",\"players\":[");
	WritePlayersSnapshot(f);
	WriteRaw(f, "]}");
	delete f;

	g_RoundsWritten++;
	g_Events.Clear();
	g_Chat.Clear();
	g_RoundEnded = false;
}

void WriteVoice(File f)
{
	char buf[1024];
	if (g_cvVoice.BoolValue)
	{
		WriteRaw(f, "\"voice\":{\"enabled\":true,\"storage\":\"embedded_in_sourcetv_demo\",\"capture_source\":\"SourceTV\",\"sourcetv_listen_all\":true,");
		WriteRaw(f, "\"server_auto_config\":[\"tv_enable 1\",\"tv_relayvoice 1\",\"tv_transmitall 1\"],");
		WriteRaw(f, "\"separation\":{\"stage\":\"postprocess_demo\",\"speaker_key\":\"voice packet sender slot mapped through participants[].slot/steamid64\",\"timing_key\":\"demo tick mapped to match timeline by the demo parser\",\"recommended_output\":\"voice_segments[] grouped by steamid64 with start_tick/end_tick/start_seconds/end_seconds and audio path\"},");
		if (StrEqual(g_GameDir, "csgo"))
		{
			WriteRaw(f, "\"playback_console\":{\"tv_listen_voice_indices\":\"-1\",\"tv_listen_voice_indices_h\":\"-1\"},");
		}
		Format(buf, sizeof(buf), "\"privacy_notice_required\":%s,", g_cvPrivacy.BoolValue ? "true" : "false");
		WriteRaw(f, buf);
	}
	else
	{
		WriteRaw(f, "\"voice\":{\"enabled\":false,\"storage\":\"none\",\"reason\":\"disabled_by_config\",");
	}

	// Kept even with voice off: it is the roster the empty-recording rule and the backend rely on.
	WriteRaw(f, "\"participants\":[");
	Participant p;
	char name[MAX_NAME_LENGTH * 2];
	for (int i = 0; i < g_Participants.Length; i++)
	{
		g_Participants.GetArray(i, p);
		JsonQuote(p.name, name, sizeof(name));
		Format(buf, sizeof(buf), "%s{\"steamid64\":\"%s\",\"name\":%s,\"slot\":%d,\"team\":\"%s\",\"first_seen_time\":%d,\"last_seen_time\":%d}",
			i > 0 ? "," : "", p.steamid, name, p.slot, p.team, p.first, p.last);
		WriteRaw(f, buf);
	}
	WriteRaw(f, "]}");
}

// Streams <uuid>.json(.tmp): header, voice, then the rounds file verbatim. final adds end_time and scores
// (the provisional snapshot has none, like cs2-demos).
bool Meta_WriteJson(bool final)
{
	char path[PLATFORM_MAX_PATH], tmp[PLATFORM_MAX_PATH], rounds[PLATFORM_MAX_PATH], map[PLATFORM_MAX_PATH * 2], buf[1024];
	DemoPath(g_Uuid, ".json", path, sizeof(path));
	DemoPath(g_Uuid, ".json.tmp", tmp, sizeof(tmp));
	DemoPath(g_Uuid, ".rounds", rounds, sizeof(rounds));

	File f = OpenFile(tmp, "wb");
	if (f == null)
	{
		return false;
	}
	JsonQuote(g_Map, map, sizeof(map));
	Format(buf, sizeof(buf), "{\"demo_uuid\":%s,\"platform\":\"source\",\"game\":\"%s\",\"map\":%s,\"start_time\":%d,",
		g_Uuid, g_GameDir, map, g_StartTime);
	WriteRaw(f, buf);
	if (g_MatchId[0] != 0)
	{
		JsonQuote(g_MatchId, buf, sizeof(buf));
		WriteRaw(f, "\"match_id\":");
		WriteRaw(f, buf);
		WriteRaw(f, ",");
	}
	if (g_FastDL[0] != 0)
	{
		JsonQuote(g_FastDL, buf, sizeof(buf));
		WriteRaw(f, "\"map_source\":{\"fastdl\":");
		WriteRaw(f, buf);
		if (g_MapSize > 0)
		{
			Format(buf, sizeof(buf), ",\"size\":%d", g_MapSize);
			WriteRaw(f, buf);
		}
		if (g_MapSize > 0 && g_MapRead == g_MapSize && g_MapFile == null)
		{
			Format(buf, sizeof(buf), ",\"crc32\":\"%08x\"", g_MapCrc);
			WriteRaw(f, buf);
		}
		WriteRaw(f, "},");
	}
	if (final)
	{
		Format(buf, sizeof(buf), "\"end_time\":%d,\"ct_score\":%d,\"t_score\":%d,", GetTime(), GetTeamScore(3), GetTeamScore(2));
		WriteRaw(f, buf);
	}
	WriteVoice(f);
	WriteRaw(f, ",\"rounds\":[");

	File src = OpenFile(rounds, "rb");
	if (src != null)
	{
		char block[4097];
		int n;
		while ((n = src.ReadString(block, sizeof(block), sizeof(block) - 1)) > 0)
		{
			block[n] = 0;
			WriteRaw(f, block);
		}
		delete src;
	}
	WriteRaw(f, "]}");
	bool ok = f.Flush();
	delete f;

	if (!ok)
	{
		DeleteFile(tmp);
		return false;
	}
	// rename(2) replaces atomically on Linux; Windows refuses to overwrite, so delete first there.
	if (!RenameFile(path, tmp) && !(DeleteFile(path) && RenameFile(path, tmp)))
	{
		DeleteFile(tmp);
		return false;
	}
	return true;
}

// ---------------------------------------------------------------------------------------------------------
// Game events
// ---------------------------------------------------------------------------------------------------------

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	if (g_Recording)
	{
		if (g_MatchId[0] == 0 && !g_MatchIdRetried)
		{
			g_MatchIdRetried = true;
			FetchMatchId();
		}
		CaptureParticipants();
		FlushRound();
		// The snapshot is refreshed every round: a crash mid-match still leaves the roster and played
		// rounds on disk for recovery.
		Meta_WriteJson(false);
	}
	else
	{
		RequestFrame(Frame_StartRecord);
	}
}

public void Frame_StartRecord(any unused)
{
	if (!g_Recording)
	{
		ServerCommand("tv_record");
	}
}

bool HasCsProp(const char[] prop)
{
	return FindSendPropInfo("CCSGameRulesProxy", prop) != -1;
}

public void Event_RoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_Recording)
	{
		return;
	}
	int team = event.GetInt(StrEqual(name, "round_end") ? "winner" : "team");
	strcopy(g_RoundWinner, sizeof(g_RoundWinner), team == 2 ? "T" : (team == 3 ? "CT" : ""));
	g_RoundWarmup = HasCsProp("m_bWarmupPeriod") && GameRules_GetProp("m_bWarmupPeriod") != 0;
	g_RoundNum = HasCsProp("m_totalRoundsPlayed") ? GameRules_GetProp("m_totalRoundsPlayed") : GetTeamScore(2) + GetTeamScore(3);
	g_RoundEnded = true;
}

public void Event_WarmupEnd(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_Recording)
	{
		return;
	}
	g_RoundWinner[0] = 0;
	g_RoundWarmup = true;
	g_RoundNum = HasCsProp("m_totalRoundsPlayed") ? GameRules_GetProp("m_totalRoundsPlayed") : 0;
	g_RoundEnded = true;
}

public void Event_MatchEnd(Event event, const char[] name, bool dontBroadcast)
{
	ServerCommand("tv_stoprecord");
}

bool EventHas(Event event, const char[] key)
{
	char v[4];
	event.GetString(key, v, sizeof(v), "\x01");
	return v[0] != 1;
}

// Optional player_death keys (CS:GO has them, CS:S/TF2 mostly do not) are emitted only when present.
void AppendEventInt(Event event, const char[] key, const char[] outKey, char[] buf, int maxlen)
{
	if (EventHas(event, key))
	{
		Format(buf, maxlen, "%s,\"%s\":%d", buf, outKey, event.GetInt(key));
	}
}

void AppendEventBool(Event event, const char[] key, const char[] outKey, char[] buf, int maxlen)
{
	if (EventHas(event, key))
	{
		Format(buf, maxlen, "%s,\"%s\":%s", buf, outKey, event.GetBool(key) ? "true" : "false");
	}
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_Recording)
	{
		return;
	}
	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	int assister = EventHas(event, "assister") ? GetClientOfUserId(event.GetInt("assister")) : 0;

	// TF2 reports headshots as customkill 1 (TF_CUSTOM_HEADSHOT).
	bool headshot = event.GetBool("headshot") || (StrEqual(g_GameDir, "tf") && event.GetInt("customkill") == 1);

	char vic[256], att[256], ass[256], weapon[64], qweapon[160], buf[EVENT_BLOCK];
	PlayerRef(victim, vic, sizeof(vic));
	PlayerRef(attacker, att, sizeof(att));
	if (assister > 0)
	{
		PlayerRef(assister, ass, sizeof(ass));
	}
	else
	{
		strcopy(ass, sizeof(ass), "null");
	}
	event.GetString("weapon", weapon, sizeof(weapon));
	JsonQuote(weapon, qweapon, sizeof(qweapon));

	Format(buf, sizeof(buf), "{\"time\":%d,\"event\":\"player_death\",\"data\":{\"victim\":%s,\"attacker\":%s,\"assister\":%s,\"weapon\":%s,\"headshot\":%s",
		GetTime(), vic, att, ass, qweapon, headshot ? "true" : "false");
	AppendEventInt(event, "dominated", "dominated", buf, sizeof(buf));
	AppendEventInt(event, "revenge", "revenge", buf, sizeof(buf));
	AppendEventInt(event, "wipe", "wipe", buf, sizeof(buf));
	AppendEventInt(event, "penetrated", "penetrated", buf, sizeof(buf));
	AppendEventBool(event, "noscope", "noscope", buf, sizeof(buf));
	AppendEventBool(event, "thrusmoke", "throughsmoke", buf, sizeof(buf));
	AppendEventBool(event, "attackerblind", "attackerblinded", buf, sizeof(buf));
	if (EventHas(event, "distance"))
	{
		Format(buf, sizeof(buf), "%s,\"distance\":%.2f", buf, event.GetFloat("distance"));
	}
	StrCat(buf, sizeof(buf), "}}");
	g_Events.PushString(buf);

	if (attacker > 0 && attacker != victim)
	{
		AddStat(attacker, STAT_KILLS, 1);
		if (headshot)
		{
			AddStat(attacker, STAT_HS, 1);
		}
	}
	AddStat(victim, STAT_DEATHS, 1);
	if (assister > 0)
	{
		AddStat(assister, STAT_ASSISTS, 1);
	}
}

public void Event_PlayerHurt(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_Recording)
	{
		return;
	}
	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	if (attacker <= 0 || attacker == victim)
	{
		return;
	}
	// CS: dmg_health (health actually removed); TF2: damageamount.
	AddStat(attacker, STAT_DAMAGE, EventHas(event, "dmg_health") ? event.GetInt("dmg_health") : event.GetInt("damageamount"));
}

public void OnClientSayCommand_Post(int client, const char[] command, const char[] sArgs)
{
	if (!g_Recording || !IsRealPlayer(client))
	{
		return;
	}
	char text[256];
	strcopy(text, sizeof(text), sArgs);
	StripQuotes(text);
	if (text[0] == 0 || text[0] == '!' || text[0] == '/')
	{
		return; // admin-style commands are not chat (cs2-demos rule)
	}
	char ref[256], msg[EVENT_BLOCK - 384], buf[EVENT_BLOCK];
	PlayerRef(client, ref, sizeof(ref));
	ref[strlen(ref) - 1] = 0;
	JsonQuote(text, msg, sizeof(msg));
	Format(buf, sizeof(buf), "%s,\"message\":%s,\"time\":%d,\"team\":%s}", ref, msg, GetTime(), StrEqual(command, "say_team") ? "true" : "false");
	g_Chat.PushString(buf);
	RememberParticipant(client, false);
}
