// The current match (PROTOCOL.md §3 `match`): a new id on every map start, sent in every sync, read by other
// plugins through FluteConnect_GetMatchId.

void Match_Init()
{
	HookEventEx("round_start", OnMatchRoundStart, EventHookMode_PostNoCopy);
	HookEventEx("round_end", OnMatchRoundEnd, EventHookMode_PostNoCopy);
}

void Match_Start()
{
	FormatEx(g_MatchId, sizeof(g_MatchId), "%04x%04x%04x%04x", GetURandomInt() & 0xFFFF, GetURandomInt() & 0xFFFF,
		GetURandomInt() & 0xFFFF, GetURandomInt() & 0xFFFF);
	GetCurrentMap(g_MatchMap, sizeof(g_MatchMap));
	FormatIso8601(GetTime(), g_MatchStartedAt, sizeof(g_MatchStartedAt));
	g_RoundOver = false;
}

void Match_Clear()
{
	g_MatchId[0] = 0;
}

public void OnMatchRoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_RoundOver = false;
}

public void OnMatchRoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	g_RoundOver = true;
}

// The round_num FluteSourceDemos writes for this round: m_totalRoundsPlayed read at round_end, which CS:GO bumps
// before it fires the event, so a live round is one ahead of the counter. -1 = unknown: warmup, or a game that
// counts rounds by team score (CS:S, TF2, DoD:S), where a draw or a stalemate cannot be told before the round ends.
int Match_Round()
{
	if (GetEngineVersion() != Engine_CSGO || FindEntityByClassname(-1, "cs_gamerules") == -1 || InWarmup())
	{
		return -1;
	}
	int played = GameRules_GetProp("m_totalRoundsPlayed");
	return g_RoundOver ? played : played + 1;
}

// null when there is no match yet.
JSONObject Match_Json()
{
	if (!g_MatchId[0])
	{
		return null;
	}
	JSONObject match = new JSONObject();
	match.SetString("id", g_MatchId);
	match.SetString("map", g_MatchMap);
	match.SetString("started_at", g_MatchStartedAt);
	int round = Match_Round();
	if (round >= 0)
	{
		match.SetInt("round", round);
	}
	EngineVersion engine = GetEngineVersion();
	if (engine == Engine_CSGO || engine == Engine_CSS || engine == Engine_TF2 || engine == Engine_DODS)
	{
		JSONArray teams = new JSONArray();
		char key[17], name[64];
		for (int team = 2; team < GetTeamCount() && teams.Length < 8; team++)
		{
			TeamKey(team, key, sizeof(key));
			if (!key[0])
			{
				continue;
			}
			JSONObject t = new JSONObject();
			t.SetString("key", key);
			TeamTitle(team, name, sizeof(name));
			t.SetString("name", name);
			t.SetInt("score", GetTeamScore(team));
			teams.Push(t);
			delete t;
		}
		match.Set("teams", teams);
		delete teams;
	}
	return match;
}

void TeamTitle(int team, char[] out, int maxlen)
{
	EngineVersion engine = GetEngineVersion();
	if (engine == Engine_CSGO || engine == Engine_CSS)
	{
		strcopy(out, maxlen, team == 2 ? "Terrorists" : "Counter-Terrorists");
		return;
	}
	GetTeamName(team, out, maxlen);
}

public any Native_GetMatchId(Handle plugin, int numParams)
{
	SetNativeString(1, g_MatchId, GetNativeCell(2));
	return g_MatchId[0] != 0;
}
