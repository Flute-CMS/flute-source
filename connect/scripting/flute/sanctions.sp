// Bans and chat / voice blocks issued or lifted on the server, reported to the site as ban.issued / ban.lifted /
// comms.issued / comms.lifted. The only sources are forwards of the admin systems themselves (signatures checked
// against their sources, October 2026): a typed command proves neither the right to ban nor that the ban happened.
// The handlers are plain publics — nothing is called in those plugins, so the plugin loads without any of them.
// basecomm's own forwards carry no length, reason or admin and fire inside SourceComms++: not a source.

#define ECHO_SECONDS 30

// SourceComms++ and MaterialAdmin number the channels alike: 1 voice, 2 chat, 3 both.
#define COMMS_MUTE 1
#define COMMS_GAG 2

static void EchoKey(const char[] steam, const char[] kind, bool lifted, char[] key, int maxlen)
{
	FormatEx(key, maxlen, "%d|%s|%d", SteamToAccountId(steam), kind, lifted);
}

// A site action ran: the admin system is about to report it back as its own event.
// ponytail: an expectation nobody answers stays in the map — one short string per player and kind.
void Echo_Expect(const char[] steam, const char[] kind, bool lifted, const char[] ref)
{
	char key[48], value[96];
	EchoKey(steam, kind, lifted, key, sizeof(key));
	FormatEx(value, sizeof(value), "%d %s", GetTime() + ECHO_SECONDS, ref);
	g_Echo.SetString(key, value);
}

void Echo_Forget(const char[] steam, const char[] kind, bool lifted)
{
	char key[48];
	EchoKey(steam, kind, lifted, key, sizeof(key));
	g_Echo.Remove(key);
}

// true = this event answers a site action; ref is that action's ref ("" when it had none).
static bool Echo_Take(const char[] steam, const char[] kind, bool lifted, char[] ref, int refLen)
{
	char key[48], value[96];
	EchoKey(steam, kind, lifted, key, sizeof(key));
	ref[0] = 0;
	if (!g_Echo.GetString(key, value, sizeof(value)))
	{
		return false;
	}
	g_Echo.Remove(key);
	if (StringToInt(value) < GetTime())
	{
		return false;
	}
	strcopy(ref, refLen, value[FindCharInString(value, ' ') + 1]);
	return true;
}

// kind: "ban", "gag" or "mute". target: a client index, or 0 with `auth` = the Steam id the admin system named.
// admin: a client index, anything else = the console. minutes: 0 = permanent.
static void Report(const char[] kind, bool lifted, int target, const char[] auth, int admin, int minutes, const char[] reason, const char[] source)
{
	char steam[32], name[MAX_NAME_LENGTH], ref[65];
	if (target > 0 && target <= MaxClients && g_SteamId[target][0])
	{
		strcopy(steam, sizeof(steam), g_SteamId[target]);
		GetClientName(target, name, sizeof(name));
	}
	else
	{
		strcopy(steam, sizeof(steam), auth);
	}
	if (SteamToAccountId(steam) == 0)
	{
		return; // a bot, an IP, a LAN id
	}

	JSONObject data = new JSONObject();
	if (Echo_Take(steam, kind, lifted, ref, sizeof(ref)))
	{
		// The echo of a site action: with its ref it is a confirmation, without one the site cannot tell it
		// from a new sanction.
		if (!ref[0])
		{
			delete data;
			return;
		}
		data.SetString("ref", ref);
	}
	bool ban = StrEqual(kind, "ban");
	if (!ban)
	{
		data.SetString("type", kind);
	}
	if (!lifted)
	{
		data.SetString("reason", reason);
		data.SetInt("duration", minutes * 60);
	}
	if (admin > 0 && admin <= MaxClients && IsClientInGame(admin) && g_SteamId[admin][0])
	{
		JSONObject identity = IdentityJson(g_SteamId[admin]);
		data.Set("admin", identity);
		delete identity;
		char adminName[MAX_NAME_LENGTH];
		GetClientName(admin, adminName, sizeof(adminName));
		data.SetString("admin_name", adminName);
	}
	data.SetString("source", source);

	char type[16];
	FormatEx(type, sizeof(type), "%s.%s", ban ? "ban" : "comms", lifted ? "lifted" : "issued");
	Events_Push(type, steam, name, data);
	Sync_Soon();
}

static void ReportComms(int channels, bool lifted, int target, const char[] auth, int admin, int minutes, const char[] reason, const char[] source)
{
	if (minutes < 0)
	{
		return; // "until the player reconnects": no length to report
	}
	if (channels & COMMS_GAG)
	{
		Report("gag", lifted, target, auth, admin, minutes, reason, source);
	}
	if (channels & COMMS_MUTE)
	{
		Report("mute", lifted, target, auth, admin, minutes, reason, source);
	}
}

// ---- SourceMod core (basebans, any plugin calling BanClient / BanIdentity / RemoveBan) ----

// SourceBans++ and MaterialAdmin put a short engine ban behind their own through the same natives, so with either
// loaded these forwards would report a 5-minute ban for every real one.
static bool CoreBans()
{
	return !LibraryExists("sourcebans++") && !LibraryExists("materialadmin");
}

public Action OnBanClient(int client, int time, int flags, const char[] reason, const char[] kick_message, const char[] command, any source)
{
	if (CoreBans() && !(flags & BANFLAG_IP))
	{
		Report("ban", false, client, "", source, time, reason, "sourcemod");
	}
	return Plugin_Continue;
}

public Action OnBanIdentity(const char[] identity, int time, int flags, const char[] reason, const char[] command, any source)
{
	if (CoreBans() && (flags & BANFLAG_AUTHID))
	{
		Report("ban", false, 0, identity, source, time, reason, "sourcemod");
	}
	return Plugin_Continue;
}

public Action OnRemoveBan(const char[] identity, int flags, const char[] command, any source)
{
	if (CoreBans() && (flags & BANFLAG_AUTHID))
	{
		Report("ban", true, 0, identity, source, 0, "", "sourcemod");
	}
	return Plugin_Continue;
}

// ---- SourceBans++ (sbpp_main) ----

public void SBPP_OnBanPlayer(int iAdmin, int iTarget, int iTime, const char[] sReason)
{
	// It also fires without a reason, when the admin is only being shown the reason menu; and with target -1 for
	// an offline ban, which names nobody.
	if (iTarget > 0 && sReason[0])
	{
		Report("ban", false, iTarget, "", iAdmin, iTime, sReason, "sourcebans");
	}
}

// ---- SourceComms++ (sbpp_comms) ----

public void SourceComms_OnBlockAdded(int client, int target, int time, int type, char[] reason)
{
	if (type >= 1 && type <= 3)
	{
		ReportComms(type, false, target, "", client, time, reason, "sourcecomms");
	}
}

public void SourceComms_OnBlockRemoved(int client, int target, int type, char[] reason)
{
	// 4..6 = unmute / ungag / unsilence by an admin; the 14..16 "temp" types are blocks that ran out.
	if (type >= 4 && type <= 6)
	{
		ReportComms(type - 3, true, target, "", client, 0, "", "sourcecomms");
	}
}

// ---- MaterialAdmin ----

public void MAOnClientBanned(int iClient, int iTarget, char[] sIp, char[] sSteamID, char[] sName, int iTime, char[] sReason)
{
	if (iTime >= 0)
	{
		Report("ban", false, iTarget, sSteamID, iClient, iTime, sReason, "materialadmin");
	}
}

public void MAOnClientAddBanned(int iClient, char[] sIp, char[] sSteamID, int iTime, char[] sReason)
{
	if (iTime >= 0)
	{
		Report("ban", false, 0, sSteamID, iClient, iTime, sReason, "materialadmin");
	}
}

public void MAOnClientUnBanned(int iClient, char[] sIp, char[] sSteamID, char[] sReason)
{
	Report("ban", true, 0, sSteamID, iClient, 0, "", "materialadmin");
}

public void MAOnClientMuted(int iClient, int iTarget, char[] sIp, char[] sSteamID, char[] sName, int iType, int iTime, char[] sReason)
{
	ReportComms(iType, false, iTarget, sSteamID, iClient, iTime, sReason, "materialadmin");
}

public void MAOnClientUnMuted(int iClient, int iTarget, char[] sIp, char[] sSteamID, char[] sName, int iType, char[] sReason)
{
	ReportComms(iType, true, iTarget, sSteamID, iClient, 0, "", "materialadmin");
}
