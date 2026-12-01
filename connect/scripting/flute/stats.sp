// player.stats and the tags of player.death, read from the game's own events. Counted on Counter-Strike (CS:GO,
// CS:S), TF2 and L4D2 only: other games announce nothing these figures can rely on (a deathmatch puts everyone
// in one team, so every kill would read as a teamkill).

// Values of tf2_stocks.inc, which is not included: it would bind the plugin to the TF2 extension.
#define TF_DEATHFLAG_KILLERDOMINATION (1 << 0)
#define TF_DEATHFLAG_KILLERREVENGE (1 << 2)
#define TF_DEATHFLAG_DEADRINGER (1 << 5)

void Stats_Init()
{
	EngineVersion engine = GetEngineVersion();
	bool cs = engine == Engine_CSGO || engine == Engine_CSS;
	if (cs)
	{
		HookEventEx("round_start", OnStatsRoundStart, EventHookMode_PostNoCopy);
		HookEventEx("weapon_fire", OnStatsWeaponFire);
		HookEventEx("round_mvp", OnStatsPlayerEvent);
		HookEventEx("bomb_planted", OnStatsPlayerEvent);
		HookEventEx("bomb_defused", OnStatsPlayerEvent);
		HookEventEx("bomb_exploded", OnStatsPlayerEvent);
		HookEventEx("hostage_rescued", OnStatsPlayerEvent);
	}
	if (cs || engine == Engine_TF2 || engine == Engine_Left4Dead2)
	{
		HookEventEx("player_hurt", OnStatsHurt);
	}
	else
	{
		CreateTimer(60.0, Timer_StatsMinute, _, TIMER_REPEAT); // no rounds to cut at
	}
}

bool InWarmup()
{
	switch (GetEngineVersion())
	{
		case Engine_CSGO: return GameRules_GetProp("m_bWarmupPeriod") != 0;
		case Engine_TF2: return GameRules_GetProp("m_bInWaitingForPlayers") != 0;
	}
	return false;
}

// TF2's Dead Ringer fires player_death for a spy who only pretends to die.
bool IsFakeDeath(Event event)
{
	return GetEngineVersion() == Engine_TF2 && (event.GetInt("death_flags") & TF_DEATHFLAG_DEADRINGER) != 0;
}

void Stats_Count(int client, int stat, int amount)
{
	if (client > 0 && g_cvStats.BoolValue && !IsFakeClient(client) && g_SteamId[client][0] && !InWarmup())
	{
		StatAdd(g_Stats[client], stat, amount);
	}
}

// Counts suicides and teamkills; returns the tags of a kill of an enemy.
int Stats_OnDeath(Event event, int victim, int attacker)
{
	EngineVersion engine = GetEngineVersion();
	bool cs = engine == Engine_CSGO || engine == Engine_CSS;
	if (!cs && engine != Engine_TF2)
	{
		return 0;
	}
	if (attacker == victim)
	{
		Stats_Count(victim, Stat_Suicides, 1);
		return 0;
	}
	if (attacker <= 0 || victim <= 0)
	{
		return 0;
	}
	if (GetClientTeam(attacker) == GetClientTeam(victim))
	{
		Stats_Count(attacker, Stat_Teamkills, 1);
		return 0;
	}

	int tags = 0;
	if (cs)
	{
		if (g_FirstBloodPending)
		{
			g_FirstBloodPending = false;
			tags |= Tag_FirstBlood;
		}
		if (event.GetInt("dominated") > 0)
		{
			tags |= Tag_Domination;
		}
		if (event.GetInt("revenge") > 0)
		{
			tags |= Tag_Revenge;
		}
	}
	if (engine == Engine_CSGO)
	{
		if (event.GetBool("noscope"))
		{
			tags |= Tag_NoScope;
		}
		if (event.GetBool("thrusmoke"))
		{
			tags |= Tag_ThruSmoke;
		}
		if (event.GetInt("penetrated") > 0)
		{
			tags |= Tag_Wallbang;
		}
		if (event.GetBool("attackerblind"))
		{
			tags |= Tag_Blind;
		}
	}
	if (engine == Engine_TF2)
	{
		int flags = event.GetInt("death_flags");
		if (flags & TF_DEATHFLAG_KILLERDOMINATION)
		{
			tags |= Tag_Domination;
		}
		if (flags & TF_DEATHFLAG_KILLERREVENGE)
		{
			tags |= Tag_Revenge;
		}
	}
	return tags;
}

public void OnStatsRoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_FirstBloodPending = true;
}

public void OnStatsWeaponFire(Event event, const char[] name, bool dontBroadcast)
{
	char weapon[64];
	event.GetString("weapon", weapon, sizeof(weapon));
	if (IsShotWeapon(weapon))
	{
		Stats_Count(GetClientOfUserId(event.GetInt("userid")), Stat_Shots, 1);
	}
}

public void OnStatsPlayerEvent(Event event, const char[] name, bool dontBroadcast)
{
	int stat = Stat_Hostages;
	if (StrEqual(name, "round_mvp"))
	{
		stat = Stat_Mvp;
	}
	else if (StrEqual(name, "bomb_planted"))
	{
		stat = Stat_BombsPlanted;
	}
	else if (StrEqual(name, "bomb_defused"))
	{
		stat = Stat_BombsDefused;
	}
	else if (StrEqual(name, "bomb_exploded"))
	{
		stat = Stat_BombsExploded; // userid is the planter
	}
	Stats_Count(GetClientOfUserId(event.GetInt("userid")), stat, 1);
}

public void OnStatsHurt(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	if (attacker <= 0 || victim <= 0 || attacker == victim || GetClientTeam(attacker) == GetClientTeam(victim))
	{
		return;
	}
	EngineVersion engine = GetEngineVersion();
	Stats_Count(attacker, Stat_Damage, event.GetInt(engine == Engine_TF2 ? "damageamount" : "dmg_health"));
	if (engine != Engine_CSGO && engine != Engine_CSS)
	{
		return;
	}
	char weapon[64];
	event.GetString("weapon", weapon, sizeof(weapon));
	// Each shotgun pellet is its own player_hurt: one shot counts one hit per victim, or hits outgrow shots.
	int tick = GetGameTickCount();
	if (IsShotWeapon(weapon) && (g_HitTick[attacker] != tick || g_HitVictim[attacker] != victim))
	{
		Stats_Count(attacker, Stat_Hits, 1);
	}
	g_HitTick[attacker] = tick;
	g_HitVictim[attacker] = victim;
}

public Action Timer_StatsMinute(Handle timer)
{
	Stats_Flush();
	return Plugin_Continue;
}

public void OnMapEnd()
{
	Stats_Flush();
	Match_Clear();
}

// One span: a player.stats for everyone with something new, or only for client.
void Stats_Flush(int client = 0)
{
	g_StatsSpan++;
	int last = client > 0 ? client : MaxClients;
	for (int i = client > 0 ? client : 1; i <= last; i++)
	{
		Stats_Send(i);
	}
}

void Stats_Send(int client)
{
	char counters[512];
	if (!g_SteamId[client][0] || StatsTake(g_Stats[client], counters, sizeof(counters)) == 0)
	{
		return;
	}
	char id[64], name[MAX_NAME_LENGTH];
	StatsEventId(g_RunId, g_StatsSpan, g_SteamId[client], id, sizeof(id));
	GetClientName(client, name, sizeof(name));
	JSONObject data = new JSONObject();
	JSONObject parsed = JSONObject.FromString(counters);
	data.Set("counters", parsed);
	delete parsed;
	Events_Push("player.stats", g_SteamId[client], name, data, id);
}
