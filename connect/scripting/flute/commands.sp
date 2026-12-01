// Command delivery (PROTOCOL.md §4): dedupe, delay, expiry, offline deferral, raw console lines.
// An offline player's command is acked `deferred` and NOT kept: the site stays the source of truth and re-delivers
// it at the early sync that follows the join, so a command cancelled or expired on the site meanwhile never runs.

enum Outcome
{
	Outcome_Done,
	Outcome_Failed,      // g_OutcomeReason says why
	Outcome_Offline      // target player not on the server
}


Outcome Fail(const char[] reason)
{
	strcopy(g_OutcomeReason, sizeof(g_OutcomeReason), reason);
	return Outcome_Failed;
}

void Commands_Receive(JSONObject cmd)
{
	int id = cmd.GetInt("id");
	char claim[128];
	cmd.GetString("claim_token", claim, sizeof(claim));

	if (State_IsDone(id))
	{
		State_PushAck(id, claim, "done");
		return;
	}
	// Re-delivery of something we still hold: keep the newest claim token, don't run it twice.
	if (RefreshClaim(State_Pending(), id, claim))
	{
		return;
	}

	int delay = cmd.HasKey("delay") ? cmd.GetInt("delay") : 0;
	cmd.SetInt("_run_at", GetTime() + (delay > 0 ? delay : 0));
	State_Pending().Push(cmd);
}

static bool RefreshClaim(JSONArray list, int id, const char[] claim)
{
	for (int i = 0; i < list.Length; i++)
	{
		JSONObject c = view_as<JSONObject>(list.Get(i));
		bool match = c.GetInt("id") == id;
		if (match)
		{
			c.SetString("claim_token", claim);
		}
		delete c;
		if (match)
		{
			return true;
		}
	}
	return false;
}

bool CommandExpired(JSONObject cmd)
{
	if (!cmd.HasKey("expires_at") || cmd.IsNull("expires_at"))
	{
		return false;
	}
	char iso[40];
	cmd.GetString("expires_at", iso, sizeof(iso));
	int until = ParseIso8601(iso);
	return until > 0 && Now() > until;
}

void CommandSteamId(JSONObject cmd, char[] out, int maxlen)
{
	out[0] = 0;
	if (!cmd.HasKey("player") || cmd.IsNull("player"))
	{
		return;
	}
	JSONObject player = view_as<JSONObject>(cmd.Get("player"));
	if (player.HasKey("identity") && !player.IsNull("identity"))
	{
		JSONObject identity = view_as<JSONObject>(player.Get("identity"));
		char type[16];
		identity.GetString("type", type, sizeof(type));
		if (StrEqual(type, "steam"))
		{
			identity.GetString("value", out, maxlen);
		}
		delete identity;
	}
	delete player;
}

// Runs every due pending command (1 s timer and right after a sync).
void Commands_ProcessPending()
{
	JSONArray pending = State_Pending();
	if (pending.Length == 0)
	{
		return;
	}
	int now = GetTime();
	bool changed;
	for (int i = 0; i < pending.Length; i++)
	{
		JSONObject cmd = view_as<JSONObject>(pending.Get(i));
		if (cmd.GetInt("_run_at") <= now)
		{
			pending.Remove(i--);
			Deliver(cmd);
			changed = true;
		}
		delete cmd;
	}
	if (changed)
	{
		State_Save();
		Sync_Soon();
	}
}

// Executes one command and queues its ack.
void Deliver(JSONObject cmd)
{
	int id = cmd.GetInt("id");
	char claim[128], steam[24];
	cmd.GetString("claim_token", claim, sizeof(claim));
	CommandSteamId(cmd, steam, sizeof(steam));

	if (State_IsDone(id))
	{
		State_PushAck(id, claim, "done");
		return;
	}
	if (CommandExpired(cmd))
	{
		State_PushAck(id, claim, "failed", "expired");
		return;
	}

	Outcome result;
	int client = FindClientBySteamId(steam);
	bool requireOnline = cmd.HasKey("require_online") && cmd.GetBool("require_online");
	if (requireOnline && client == 0)
	{
		result = Outcome_Offline;
	}
	else
	{
		char kind[16];
		cmd.GetString("kind", kind, sizeof(kind));
		result = StrEqual(kind, "raw") ? RunRaw(cmd) : Actions_Run(cmd, steam, client);
	}

	switch (result)
	{
		case Outcome_Done:
		{
			State_MarkDone(id);
			State_PushAck(id, claim, "done");
		}
		case Outcome_Failed:
		{
			LogMessage("command #%d failed: %s", id, g_OutcomeReason);
			State_PushAck(id, claim, "failed", g_OutcomeReason);
		}
		case Outcome_Offline:
		{
			// require_online: the site gates it by the player list, a retry_in would only delay the join delivery.
			State_PushAck(id, claim, "deferred", "player_offline", requireOnline ? 0 : DEFER_RETRY);
		}
	}
}

static Outcome RunRaw(JSONObject cmd)
{
	if (!g_cvAllowRaw.BoolValue)
	{
		return Fail("unsupported_action");
	}
	char line[1024];
	cmd.GetString("command", line, sizeof(line));
	TrimString(line);
	if (!line[0])
	{
		return Fail("invalid_args");
	}
	char rule[64];
	if (FindBlocked(line, RAW_ALWAYS_BLOCKED, rule, sizeof(rule)) || FindBlocked(line, g_Blacklist, rule, sizeof(rule)))
	{
		LogError("command #%d refused ('%s'): %s", cmd.GetInt("id"), rule, line);
		return Fail("invalid_args");
	}
	DebugLog("command #%d: %s", cmd.GetInt("id"), line);
	ServerCommand("%s", line);
	return Outcome_Done;
}

// After local work produced acks (or a player joined), sync without waiting for a long next_sync. Debounced: a sync
// already due within `seconds` is left alone.
void Sync_Soon(float seconds = SYNC_MIN)
{
	if (!g_SyncInFlight && g_NextSyncIn > seconds)
	{
		Sync_Schedule(seconds);
	}
}
