// What must survive a map change, a plugin reload or a crash — one JSON file, data/flute_connect_state.json:
//   done      {"<id>": unix}      executed ids, 24 h (delivery is at-least-once, PROTOCOL.md §4.1)
//   pending   [command…]          received, waiting for `delay` (field _run_at)
//   acks      [ack…]              not delivered to the site yet
//   sanctions {"<steam64>": {"gag": until, "mute": until, "gag_ref": …}}   local comms (no comms plugin)
//   grants    {"<steam64>": {"<group>": until}}                          native admin groups
// until = unix seconds, 0 = permanent.
// ponytail: whole-file rewrite on every change — fine for hundreds of entries.



void State_Load()
{
	BuildPath(Path_SM, g_StatePath, sizeof(g_StatePath), "data/flute_connect_state.json");
	delete g_State;
	if (FileExists(g_StatePath))
	{
		g_State = JSONObject.FromFile(g_StatePath);
		if (g_State == null)
		{
			char bad[PLATFORM_MAX_PATH];
			FormatEx(bad, sizeof(bad), "%s.corrupt", g_StatePath);
			RenameFile(bad, g_StatePath);
			LogError("state file was corrupt, moved to %s", bad);
		}
	}
	if (g_State == null)
	{
		g_State = new JSONObject();
	}
	EnsureObject("done");
	EnsureArray("pending");
	// Old versions parked local copies of deferred commands here; the site re-delivers them if still wanted.
	g_State.Remove("deferred");
	EnsureArray("acks");
	EnsureObject("sanctions");
	EnsureObject("grants");
	g_Done = view_as<JSONObject>(g_State.Get("done"));
	g_Sanctions = view_as<JSONObject>(g_State.Get("sanctions"));
	g_Grants = view_as<JSONObject>(g_State.Get("grants"));
	g_Pending = view_as<JSONArray>(g_State.Get("pending"));
	g_Acks = view_as<JSONArray>(g_State.Get("acks"));
	State_Prune();
}

static void EnsureObject(const char[] key)
{
	if (!g_State.HasKey(key))
	{
		JSONObject o = new JSONObject();
		g_State.Set(key, o);
		delete o;
	}
}

static void EnsureArray(const char[] key)
{
	if (!g_State.HasKey(key))
	{
		JSONArray a = new JSONArray();
		g_State.Set(key, a);
		delete a;
	}
}

void State_Save()
{
	char tmp[PLATFORM_MAX_PATH];
	FormatEx(tmp, sizeof(tmp), "%s.tmp", g_StatePath);
	if (g_State.ToFile(tmp, JSON_COMPACT))
	{
		DeleteFile(g_StatePath);
		RenameFile(g_StatePath, tmp);
	}
	else
	{
		LogError("cannot write %s", tmp);
	}
}

// Child containers: RIPExt's Get returns a new handle to the same JSON value (edits are shared). They are
// fetched once in State_Load; callers never delete them.

JSONObject State_Done() { return g_Done; }
JSONObject State_Sanctions() { return g_Sanctions; }
JSONObject State_Grants() { return g_Grants; }
JSONArray State_Pending() { return g_Pending; }
JSONArray State_Acks() { return g_Acks; }

bool State_IsDone(int id)
{
	char key[16];
	IntToString(id, key, sizeof(key));
	return State_Done().HasKey(key);
}

void State_MarkDone(int id)
{
	char key[16];
	IntToString(id, key, sizeof(key));
	State_Done().SetInt(key, GetTime());
}

void State_PushAck(int id, const char[] claim, const char[] status, const char[] reason = "", int retryIn = 0)
{
	JSONArray acks = State_Acks();
	// A newer outcome for the same id replaces an unsent one.
	for (int i = acks.Length - 1; i >= 0; i--)
	{
		JSONObject a = view_as<JSONObject>(acks.Get(i));
		bool same = a.GetInt("id") == id;
		delete a;
		if (same)
		{
			acks.Remove(i);
		}
	}
	JSONObject ack = new JSONObject();
	ack.SetInt("id", id);
	ack.SetString("claim_token", claim);
	ack.SetString("status", status);
	if (reason[0])
	{
		ack.SetString("reason", reason);
	}
	if (retryIn > 0)
	{
		ack.SetInt("retry_in", retryIn);
	}
	acks.Push(ack);
	delete ack;
	while (acks.Length > ACKS_MAX)
	{
		acks.Remove(0);
	}
}

// Drops executed ids older than 24 h.
void State_Prune()
{
	int now = GetTime();
	JSONObject done = State_Done();
	ArrayList old = new ArrayList(ByteCountToCells(16));
	JSONObjectKeys keys = done.Keys();
	char key[16];
	while (keys.ReadKey(key, sizeof(key)))
	{
		if (now - done.GetInt(key) > DONE_TTL)
		{
			old.PushString(key);
		}
	}
	delete keys;
	for (int i = 0; i < old.Length; i++)
	{
		old.GetString(i, key, sizeof(key));
		done.Remove(key);
	}
	delete old;
}
