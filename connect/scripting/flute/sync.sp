// POST /link/sync heartbeat loop (PROTOCOL.md §3): report players, deliver acks + events, receive commands.



void Sync_Schedule(float seconds)
{
	delete g_SyncTimer;
	g_NextSyncIn = seconds;
	g_SyncTimer = CreateTimer(seconds, Timer_Sync);
}

public Action Timer_Sync(Handle timer)
{
	g_SyncTimer = null;
	Sync_Run();
	return Plugin_Stop;
}

bool CacheSteamId(int client)
{
	return GetClientAuthId(client, AuthId_SteamID64, g_SteamId[client], sizeof(g_SteamId[]), true);
}

int FindClientBySteamId(const char[] steam64)
{
	if (!steam64[0])
	{
		return 0;
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && StrEqual(g_SteamId[i], steam64))
		{
			return i;
		}
	}
	return 0;
}

void Sync_Run()
{
	if (Config_Problem(g_LastError, sizeof(g_LastError)))
	{
		Sync_Schedule(30.0);
		return;
	}
	if (g_SyncInFlight)
	{
		return;
	}

	JSONObject body = new JSONObject();
	JSONObject platform = BuildPlatform();
	body.Set("platform", platform);
	delete platform;
	body.SetBool("full", true);
	body.SetInt("uptime", RoundToFloor(GetEngineTime()));
	body.SetInt("max_players", GetMaxHumanPlayers());

	JSONObject metrics = new JSONObject();
	char buf[128];
	GetCurrentMap(buf, sizeof(buf));
	metrics.SetString("map", buf);
	FindConVar("hostname").GetString(buf, sizeof(buf));
	metrics.SetString("hostname", buf);
	metrics.SetFloat("tickrate", 1.0 / GetTickInterval());
	body.Set("metrics", metrics);
	delete metrics;

	JSONObject match = Match_Json();
	if (match != null)
	{
		body.Set("match", match);
		delete match;
	}

	JSONArray players = BuildPlayers();
	body.Set("players", players);
	delete players;

	JSONArray acks = new JSONArray();
	JSONArray pendingAcks = State_Acks();
	g_SentAcks = pendingAcks.Length < BATCH_MAX ? pendingAcks.Length : BATCH_MAX;
	for (int i = 0; i < g_SentAcks; i++)
	{
		JSON a = pendingAcks.Get(i);
		acks.Push(a);
		delete a;
	}
	body.Set("acks", acks);
	delete acks;

	JSONArray events = new JSONArray();
	g_SentEvents = g_Events.Length < BATCH_MAX ? g_Events.Length : BATCH_MAX;
	for (int i = 0; i < g_SentEvents; i++)
	{
		JSON e = g_Events.Get(i);
		events.Push(e);
		delete e;
	}
	body.Set("events", events);
	delete events;

	g_SyncInFlight = Api("POST", "/sync", body, OnSync);
	delete body;
	if (!g_SyncInFlight)
	{
		g_SentAcks = 0;
		g_SentEvents = 0;
		Sync_Schedule(SYNC_MAX);
	}
}

JSONObject BuildPlatform()
{
	JSONObject platform = new JSONObject();
	char game[16], software[64];
	GameKey(game, sizeof(game));
	platform.SetString("game", game);
	FormatEx(software, sizeof(software), "SourceMod %s", SOURCEMOD_VERSION);
	platform.SetString("software", software);
	platform.SetString("plugin", FLUTE_PLUGIN);

	JSONObject caps = new JSONObject();
	JSONArray actions = Actions_Capabilities();
	caps.Set("actions", actions);
	delete actions;
	caps.SetBool("link", true);
	JSONArray groups = ServerGroups();
	if (groups != null)
	{
		caps.Set("groups", groups);
		delete groups;
	}

	// SourceMod menus: numbered text lines, paginated by SourceMod itself (CS:GO radio menus keep 7-9 for navigation).
	JSONObject menu = new JSONObject();
	menu.SetBool("images", false);
	menu.SetBool("descriptions", false);
	menu.SetBool("html", false);
	menu.SetBool("qr", false);
	menu.SetBool("colors", false);
	menu.SetBool("input", false);
	menu.SetInt("max_items_per_page", GetEngineVersion() == Engine_CSGO ? 6 : 7);
	menu.SetInt("max_title_len", MENU_TITLE_CHARS);
	caps.Set("menu", menu);
	delete menu;

	platform.Set("capabilities", caps);
	delete caps;
	return platform;
}

// What group.add takes as it is: the admin groups of admin_groups.cfg and those an online admin holds (SQL groups),
// minus the root/rcon ones it refuses. null when the list would not be whole: the default route is not the admin
// cache, or VIP Core takes "vip:" groups, which neither this list nor a player's list can name.
JSONArray ServerGroups()
{
	char route[16];
	Config_Get("group_routing", "default", route, sizeof(route), "admin");
	if (!StrEqual(route, "admin") || Config_Integration("vipcore", "vip_core"))
	{
		return null;
	}

	JSONArray out = new JSONArray();
	StringMap seen = new StringMap();
	char path[PLATFORM_MAX_PATH], name[64];
	// The site may name the same group "admin:<name>"; both spellings reach the admin cache.
	Config_Get("group_routing", "admin:", route, sizeof(route), "");
	bool aliased = StrEqual(route, "admin");
	BuildPath(Path_SM, path, sizeof(path), "configs/admin_groups.cfg");
	KeyValues kv = new KeyValues("Groups");
	if (kv.ImportFromFile(path) && kv.GotoFirstSubKey())
	{
		do
		{
			kv.GetSectionName(name, sizeof(name));
			AddServerGroup(out, seen, name, aliased);
		}
		while (kv.GotoNextKey());
	}
	delete kv;

	for (int i = 1; i <= MaxClients; i++)
	{
		AdminId admin = IsClientInGame(i) ? GetUserAdmin(i) : INVALID_ADMIN_ID;
		if (admin == INVALID_ADMIN_ID)
		{
			continue;
		}
		for (int g = 0; g < admin.GroupCount; g++)
		{
			admin.GetGroup(g, name, sizeof(name));
			AddServerGroup(out, seen, name, aliased);
		}
	}
	delete seen;
	return out;
}

static void AddServerGroup(JSONArray out, StringMap seen, const char[] name, bool aliased)
{
	GroupId gid = FindAdmGroup(name);
	if (out.Length < (aliased ? 199 : 200) && gid != INVALID_GROUP_ID && !IsForbiddenGroup(gid) && seen.SetValue(name, true, false))
	{
		out.PushString(name);
		if (aliased)
		{
			char prefixed[72];
			FormatEx(prefixed, sizeof(prefixed), "admin:%s", name);
			out.PushString(prefixed);
		}
	}
}

void GameKey(char[] out, int maxlen)
{
	switch (GetEngineVersion())
	{
		case Engine_CSGO: strcopy(out, maxlen, "csgo");
		case Engine_CSS: strcopy(out, maxlen, "css");
		case Engine_TF2: strcopy(out, maxlen, "tf2");
		case Engine_Left4Dead2: strcopy(out, maxlen, "l4d2");
		case Engine_Left4Dead: strcopy(out, maxlen, "l4d");
		case Engine_DODS: strcopy(out, maxlen, "dods");
		case Engine_HL2DM: strcopy(out, maxlen, "hl2dm");
		case Engine_Insurgency: strcopy(out, maxlen, "insurgency");
		case Engine_NuclearDawn: strcopy(out, maxlen, "nucleardawn");
		default: GetGameFolderName(out, maxlen);
	}
}

JSONArray BuildPlayers()
{
	JSONArray players = new JSONArray();
	char name[MAX_NAME_LENGTH];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !g_SteamId[i][0])
		{
			continue;
		}
		JSONObject p = new JSONObject();
		JSONObject id = IdentityJson(g_SteamId[i]);
		p.Set("identity", id);
		delete id;
		GetClientName(i, name, sizeof(name));
		p.SetString("name", name);
		p.SetInt("ping", RoundToFloor(GetClientAvgLatency(i, NetFlow_Outgoing) * 1000.0));

		JSONArray groups = new JSONArray();
		AdminId admin = GetUserAdmin(i);
		if (admin != INVALID_ADMIN_ID)
		{
			char group[64];
			for (int g = 0; g < admin.GroupCount; g++)
			{
				admin.GetGroup(g, group, sizeof(group));
				groups.PushString(group);
			}
		}
		p.Set("groups", groups);
		delete groups;

		JSONObject extra = new JSONObject();
		extra.SetInt("frags", GetClientFrags(i));
		extra.SetInt("deaths", GetClientDeaths(i));
		extra.SetInt("team", GetClientTeam(i));
		JSONObject ns = new JSONObject();
		ns.Set("game", extra);
		delete extra;
		p.Set("extra", ns);
		delete ns;

		players.Push(p);
		delete p;
	}
	return players;
}

public void OnSync(HTTPResponse response, any value, const char[] error)
{
	g_SyncInFlight = false;
	char code[64];
	JSONObject data = ApiResult(response, error, code, sizeof(code));
	int status = g_ApiStatus;

	if (data == null)
	{
		if (status == 429)
		{
			char retry[16];
			float wait = response.GetHeader("Retry-After", retry, sizeof(retry)) ? StringToFloat(retry) : 30.0;
			Sync_Schedule(wait > SYNC_MIN ? wait : SYNC_MIN);
		}
		else if (status == 401)
		{
			LogError("sync refused: %s", StrEqual(code, "invalid_signature") ? "invalid_signature — check the server clock (±60 s)" : g_LastError);
			Sync_Schedule(60.0);
		}
		else if (status == 0 || status >= 500)
		{
			g_Backoff = g_Backoff < 5.0 ? 5.0 : (g_Backoff * 2.0 > SYNC_MAX ? SYNC_MAX : g_Backoff * 2.0);
			LogError("sync failed (%s), retry in %.0f s", g_LastError, g_Backoff);
			Sync_Schedule(g_Backoff);
		}
		else
		{
			// 400 and friends: something in this batch is unacceptable — drop it instead of looping on it.
			LogError("sync rejected (%s): dropping %d acks and %d events", g_LastError, g_SentAcks, g_SentEvents);
			DropSent();
			Sync_Schedule(30.0);
		}
		return;
	}

	g_Backoff = 0.0;
	g_LastSyncOk = GetTime();
	g_LastError[0] = 0;
	DropSent();

	g_ServerId = data.GetInt("server_id");
	char buf[64];
	if (data.HasKey("server_time") && !data.IsNull("server_time"))
	{
		data.GetString("server_time", buf, sizeof(buf));
		int siteTime = ParseIso8601(buf);
		if (siteTime > 0)
		{
			g_ClockSkew = siteTime - GetTime();
			if (g_ClockSkew > 30 || g_ClockSkew < -30)
			{
				LogError("server clock differs from the site by %d s — signed requests fail beyond 60 s", g_ClockSkew);
			}
		}
	}
	if (data.HasKey("menu_enabled"))
	{
		g_MenuEnabled = data.GetBool("menu_enabled");
	}
	if (data.HasKey("menu_version") && !data.IsNull("menu_version"))
	{
		data.GetString("menu_version", buf, sizeof(buf));
		if (!StrEqual(buf, g_MenuVersion))
		{
			strcopy(g_MenuVersion, sizeof(g_MenuVersion), buf);
			Menu_DropAll();
		}
	}

	if (data.HasKey("commands"))
	{
		JSONArray commands = view_as<JSONArray>(data.Get("commands"));
		for (int i = 0; i < commands.Length; i++)
		{
			JSONObject c = view_as<JSONObject>(commands.Get(i));
			Commands_Receive(c);
			delete c;
		}
		delete commands;
	}
	float next = data.HasKey("next_sync") ? float(data.GetInt("next_sync")) : 30.0;
	delete data;

	Commands_ProcessPending();
	State_Save();

	if (State_Acks().Length > 0 || g_Events.Length >= BATCH_MAX)
	{
		next = SYNC_MIN;
	}
	Sync_Schedule(next < SYNC_MIN ? SYNC_MIN : (next > SYNC_MAX ? SYNC_MAX : next));
}

void DropSent()
{
	JSONArray acks = State_Acks();
	for (int i = 0; i < g_SentAcks && acks.Length > 0; i++)
	{
		acks.Remove(0);
	}
	for (int i = 0; i < g_SentEvents && g_Events.Length > 0; i++)
	{
		g_Events.Remove(0);
	}
	g_SentAcks = 0;
	g_SentEvents = 0;
}

// Site-adjusted unix time.
int Now()
{
	return GetTime() + g_ClockSkew;
}
