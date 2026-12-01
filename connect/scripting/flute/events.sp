// Game events for the site (PROTOCOL.md §6), buffered in memory and sent inside the next sync (≤ 100 per sync).



void Events_Init()
{
	g_Events = new JSONArray();
	FormatEx(g_RunId, sizeof(g_RunId), "%x%04x", GetTime(), GetURandomInt() & 0xFFFF);
	HookEventEx("player_death", OnPlayerDeath);
	// TF2 announces its rounds with teamplay_round_win; its generic round_end may be declared yet unused.
	if (GetEngineVersion() == Engine_TF2 || !HookEventEx("round_end", OnRoundEnd))
	{
		HookEventEx("teamplay_round_win", OnRoundEnd);
	}
}

bool Events_Enabled(const char[] type)
{
	char list[256], needle[40];
	g_cvEvents.GetString(list, sizeof(list));
	Format(list, sizeof(list), ",%s,", list);
	ReplaceString(list, sizeof(list), " ", "");
	FormatEx(needle, sizeof(needle), ",%s,", type);
	return StrContains(list, needle) != -1;
}

// data is consumed (deleted) by this call.
void Events_Add(const char[] type, int client, JSONObject data = null)
{
	if (!Events_Enabled(type))
	{
		delete data;
		return;
	}
	char name[MAX_NAME_LENGTH];
	bool known = client > 0 && g_SteamId[client][0];
	if (known)
	{
		GetClientName(client, name, sizeof(name));
	}
	Events_Push(type, known ? g_SteamId[client] : "", name, data);
}

// Not filtered by flute_events. steam: SteamID64, STEAM_X:Y:Z or [U:1:N] (the site takes all three), or "".
// data is consumed (deleted) by this call. id: "" = the next "<run>-<n>".
void Events_Push(const char[] type, const char[] steam, const char[] name, JSONObject data, const char[] id = "")
{
	JSONObject e = new JSONObject();
	e.SetString("type", type);
	// Set once: a batch that got no answer is sent again as is, and the site drops what it already has.
	if (id[0])
	{
		e.SetString("id", id);
	}
	else
	{
		char seq[40];
		FormatEx(seq, sizeof(seq), "%s-%d", g_RunId, ++g_EventSeq);
		e.SetString("id", seq);
	}
	e.SetInt("at", GetTime());
	if (steam[0])
	{
		JSONObject identity = IdentityJson(steam);
		e.Set("identity", identity);
		delete identity;
		if (name[0])
		{
			e.SetString("name", name);
		}
	}
	if (data == null)
	{
		data = new JSONObject();
	}
	e.Set("data", data);
	delete data;
	g_Events.Push(e);
	delete e;
	while (g_Events.Length > EVENTS_MAX)
	{
		g_Events.Remove(0); // ponytail: drop the oldest when the site is down for long; events are best-effort
	}
}

void Events_PlayerJoin(int client)
{
	Events_Add("player.join", client);
}

void Events_PlayerQuit(int client)
{
	if (!IsFakeClient(client) && g_SteamId[client][0])
	{
		JSONObject data = new JSONObject();
		data.SetInt("seconds", RoundToFloor(GetClientTime(client)));
		Events_Add("player.quit", client, data);
	}
}

void Events_Chat(int client, const char[] text)
{
	if (client > 0 && !IsFakeClient(client) && Events_Enabled("chat.message"))
	{
		JSONObject data = new JSONObject();
		data.SetString("text", text);
		Events_Add("chat.message", client, data);
	}
}

public void OnMapStart()
{
	Match_Start();
	if (g_Events == null)
	{
		return;
	}
	char map[128];
	GetCurrentMap(map, sizeof(map));
	JSONObject data = new JSONObject();
	data.SetString("map", map);
	Events_Add("map.start", 0, data);
}

public void OnPlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	if (InWarmup() || IsFakeDeath(event))
	{
		return;
	}
	// Before the bot check: a kill of a bot still takes the round's first blood.
	int tags = Stats_OnDeath(event, victim, attacker);
	if (victim <= 0 || IsFakeClient(victim) || !g_SteamId[victim][0])
	{
		return;
	}
	JSONObject data = new JSONObject();
	bool known = attacker > 0 && attacker != victim && !IsFakeClient(attacker) && g_SteamId[attacker][0];
	if (known)
	{
		JSONObject killer = IdentityJson(g_SteamId[attacker]);
		data.Set("attacker", killer);
		delete killer;
		char attackerName[MAX_NAME_LENGTH];
		GetClientName(attacker, attackerName, sizeof(attackerName));
		data.SetString("attacker_name", attackerName);
	}
	char weapon[64];
	event.GetString("weapon", weapon, sizeof(weapon));
	data.SetString("weapon", weapon);
	data.SetBool("headshot", event.GetBool("headshot"));
	char words[128];
	if (known && DeathTagsJson(tags, words, sizeof(words)) > 0)
	{
		JSONArray list = JSONArray.FromString(words);
		data.Set("tags", list);
		delete list;
	}
	Events_Add("player.death", victim, data);
}

public void OnRoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	// A frame later: the team score may not count this round yet while the event is being fired.
	RequestFrame(Frame_RoundEnd, StrEqual(name, "teamplay_round_win") ? event.GetInt("team") : event.GetInt("winner"));
}

void Frame_RoundEnd(int winner)
{
	Stats_Flush(); // a frame after round_end, so a round_mvp of the same tick is in this round
	JSONObject data = new JSONObject();
	JSONObject scores = new JSONObject();
	char key[17];
	for (int team = 2; team < GetTeamCount(); team++)
	{
		TeamKey(team, key, sizeof(key));
		if (!key[0])
		{
			continue;
		}
		scores.SetInt(key, GetTeamScore(team));
		if (team == winner)
		{
			data.SetString("winner", key);
		}
	}
	if (!data.HasKey("winner"))
	{
		data.SetString("winner", "draw");
	}
	data.Set("scores", scores);
	delete scores;
	char map[128];
	GetCurrentMap(map, sizeof(map));
	data.SetString("map", map);
	Events_Add("round.end", 0, data);
}

// "t" / "ct" on Counter-Strike, elsewhere the game's own team name in lower case ("red", "blue").
void TeamKey(int team, char[] out, int maxlen)
{
	EngineVersion engine = GetEngineVersion();
	if (engine == Engine_CSGO || engine == Engine_CSS)
	{
		strcopy(out, maxlen, team == 2 ? "t" : "ct");
		return;
	}
	GetTeamName(team, out, maxlen);
	for (int i = 0; out[i] != 0; i++)
	{
		out[i] = CharToLower(out[i]);
	}
}
