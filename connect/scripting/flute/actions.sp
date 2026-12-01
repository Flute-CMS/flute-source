// Structured actions (PROTOCOL.md §5) mapped onto the plugins the server already runs.
//
// Console templates were checked against the plugins' sources (September 2026). Every line can be overridden in
// configs/flute_connect.cfg → "templates" (a plugin renamed its command, or a plugin not listed here).
// Placeholders: {userid} {steamid} {steam2} {steam3} {accountid} {name} {reason} {minutes} {seconds} {group}
// {amount}; ban and comms lines also get {admin} and {ref}. A template containing {userid} needs the player
// online — otherwise the command waits for them.


enum struct Ctx
{
	int client;          // 0 = offline
	char steam64[24];
	char name[MAX_NAME_LENGTH];
	JSONObject args;     // borrowed
}

// Built-in template for an operation, or "" when no integration provides it.
void BuiltInTemplate(const char[] op, char[] out, int maxlen)
{
	out[0] = 0;
	bool sbpp = Config_Integration("sourcebans", "sourcebans++");
	bool ma = Config_Integration("materialadmin", "materialadmin");
	bool comms = Config_Integration("sourcecomms", "sourcecomms++") || ma;

	// sbpp/sourcebans-pp sbpp_main.sp: sm_ban <#userid|name> <minutes|0> [reason]; sm_addban <time> <steamid> [reason];
	// sm_unban <steamid|ip> [reason]. MaterialAdmin swaps sm_addban's arguments: sm_addban <steamid|ip> <time> [reason].
	if (StrEqual(op, "ban") && (sbpp || ma)) strcopy(out, maxlen, "sm_ban #{userid} {minutes} \"{reason}\"");
	else if (StrEqual(op, "ban_offline") && sbpp) strcopy(out, maxlen, "sm_addban {minutes} {steam2} \"{reason}\"");
	else if (StrEqual(op, "ban_offline") && ma) strcopy(out, maxlen, "sm_addban {steam2} {minutes} \"{reason}\"");
	else if (StrEqual(op, "unban") && (sbpp || ma)) strcopy(out, maxlen, "sm_unban {steam2}");
	// sbpp_comms / MaterialAdmin: sm_gag|sm_mute <#userid> <minutes> [reason] (online players only).
	else if (StrEqual(op, "gag") && comms) strcopy(out, maxlen, "sm_gag #{userid} {minutes} \"{reason}\"");
	else if (StrEqual(op, "mute") && comms) strcopy(out, maxlen, "sm_mute #{userid} {minutes} \"{reason}\"");
	else if (StrEqual(op, "ungag") && comms) strcopy(out, maxlen, "sm_ungag #{userid}");
	else if (StrEqual(op, "unmute") && comms) strcopy(out, maxlen, "sm_unmute #{userid}");
	// R1KO/VIP-Core: sm_addvip <#steam_id|#name|#userid> <group> <time>, time unit per sm_vip_time_mode (default 0 =
	// seconds, 0 time = forever); sm_delvip <[U:1:N]|STEAM_…>; sm_refresh_vips. Works for offline players.
	else if (StrEqual(op, "vip_add") && Config_Integration("vipcore", "vip_core")) strcopy(out, maxlen, "sm_addvip \"{steam3}\" \"{group}\" {seconds}");
	else if (StrEqual(op, "vip_remove") && Config_Integration("vipcore", "vip_core")) strcopy(out, maxlen, "sm_delvip \"{steam3}\"");
	else if (StrEqual(op, "vip_reload") && Config_Integration("vipcore", "vip_core")) strcopy(out, maxlen, "sm_refresh_vips");
	// R1KO/Shop-Core: sm_givecredits / sm_takecredits <userid|name|uniqueid> <credits> (names set in shop settings).
	else if (StrEqual(op, "credits_add") && Config_Integration("shop", "shop")) strcopy(out, maxlen, "sm_givecredits #{userid} {amount}");
	else if (StrEqual(op, "credits_take") && Config_Integration("shop", "shop")) strcopy(out, maxlen, "sm_takecredits #{userid} {amount}");
	// SourceMod core; SourceBans++/MaterialAdmin SQL admins reload through the same admin-cache rebuild.
	else if (StrEqual(op, "admin_reload")) strcopy(out, maxlen, "sm_reloadadmins");
}

void Template(const char[] op, char[] out, int maxlen)
{
	Config_Get("templates", op, out, maxlen);
	if (!out[0])
	{
		BuiltInTemplate(op, out, maxlen);
	}
}

bool HasTemplate(const char[] op)
{
	char t[256];
	Template(op, t, sizeof(t));
	return t[0] != 0;
}

bool LevelsRanks()
{
	return Config_Integration("levelsranks", "levelsranks") && GetFeatureStatus(FeatureType_Native, "LR_ChangeClientValue") == FeatureStatus_Available;
}

JSONArray Actions_Capabilities()
{
	JSONArray a = new JSONArray();
	if (g_cvAllowRaw.BoolValue)
	{
		a.PushString("raw");
	}
	static const char always[][] =
	{
		"player.kick", "message.player", "message.broadcast", "message.title", "notify.player",
		"group.add", "group.remove", "ban.apply", "ban.lift", "comms.gag", "comms.mute", "comms.unblock",
		"admin.reload", "menu.refresh"
	};
	for (int i = 0; i < sizeof(always); i++)
	{
		a.PushString(always[i]);
	}
	if (HasTemplate("vip_reload"))
	{
		a.PushString("vip.reload");
	}
	// The site must not sell what the server can't deliver.
	if (HasTemplate("credits_add") || HasTemplate("exp_add") || LevelsRanks())
	{
		a.PushString("economy.deposit");
		a.PushString("economy.withdraw");
	}
	return a;
}

Outcome Actions_Run(JSONObject cmd, const char[] steam64, int client)
{
	char action[48];
	cmd.GetString("action", action, sizeof(action));

	Ctx c;
	c.client = client;
	strcopy(c.steam64, sizeof(c.steam64), steam64);
	if (client > 0)
	{
		GetClientName(client, c.name, sizeof(c.name));
	}
	else if (cmd.HasKey("player") && !cmd.IsNull("player"))
	{
		JSONObject player = view_as<JSONObject>(cmd.Get("player"));
		if (player.HasKey("name") && !player.IsNull("name"))
		{
			player.GetString("name", c.name, sizeof(c.name));
		}
		delete player;
	}
	c.args = (cmd.HasKey("args") && !cmd.IsNull("args")) ? view_as<JSONObject>(cmd.Get("args")) : new JSONObject();

	Outcome r = Dispatch(action, c);
	delete c.args;
	return r;
}

static Outcome Dispatch(const char[] action, Ctx c)
{
	if (StrEqual(action, "player.kick")) return Kick(c);
	if (StrEqual(action, "message.player")) return MessagePlayer(c);
	if (StrEqual(action, "message.broadcast")) return Broadcast(c);
	if (StrEqual(action, "message.title")) return Title(c);
	if (StrEqual(action, "notify.player")) return Notify(c);
	if (StrEqual(action, "group.add")) return Group(c, true);
	if (StrEqual(action, "group.remove")) return Group(c, false);
	if (StrEqual(action, "economy.deposit")) return Economy(c, true);
	if (StrEqual(action, "economy.withdraw")) return Economy(c, false);
	if (StrEqual(action, "ban.apply")) return Ban(c);
	if (StrEqual(action, "ban.lift")) return Unban(c);
	if (StrEqual(action, "comms.gag")) return Block(c, "gag");
	if (StrEqual(action, "comms.mute")) return Block(c, "mute");
	if (StrEqual(action, "comms.unblock")) return Unblock(c);
	if (StrEqual(action, "admin.reload")) return RunTemplate("admin_reload", c, null);
	if (StrEqual(action, "vip.reload")) return HasTemplate("vip_reload") ? RunTemplate("vip_reload", c, null) : Fail("unsupported_action");
	if (StrEqual(action, "menu.refresh"))
	{
		if (!c.steam64[0]) Menu_DropAll(); else if (c.client > 0) Menu_Forget(c.client);
		return Outcome_Done;
	}
	return Fail("unsupported_action");
}

void Arg(Ctx c, const char[] key, char[] out, int maxlen)
{
	out[0] = 0;
	if (c.args.HasKey(key) && !c.args.IsNull(key))
	{
		c.args.GetString(key, out, maxlen);
	}
}

// Seconds from "duration"; numbers may arrive as JSON ints or strings.
int ArgInt(Ctx c, const char[] key, int def = 0)
{
	char buf[32];
	Arg(c, key, buf, sizeof(buf));
	return buf[0] ? StringToInt(buf) : (c.args.HasKey(key) && !c.args.IsNull(key) ? c.args.GetInt(key) : def);
}

// Site text that may end up in a console line or a ban record: cleaned and cut by CleanArg.
void TextArg(Ctx c, const char[] key, char[] out, int maxlen, int limit)
{
	Arg(c, key, out, maxlen);
	CleanArg(out, limit);
}

// Fills a template and runs it. Offline when it needs {userid} and the player is not here.
Outcome RunTemplate(const char[] op, Ctx c, StringMap extra)
{
	char line[512];
	Template(op, line, sizeof(line));
	if (!line[0])
	{
		return Fail("unsupported_action");
	}
	if (StrContains(line, "{userid}") != -1 && c.client == 0)
	{
		return Outcome_Offline;
	}

	char buf[128];
	if (c.client > 0)
	{
		IntToString(GetClientUserId(c.client), buf, sizeof(buf));
		ReplaceString(line, sizeof(line), "{userid}", buf);
	}
	if (StrContains(line, "{steam") != -1 || StrContains(line, "{accountid}") != -1)
	{
		int account = SteamId64ToAccountId(c.steam64);
		if (account == 0)
		{
			return Fail("invalid_args");
		}
		ReplaceString(line, sizeof(line), "{steamid}", c.steam64);
		FormatEx(buf, sizeof(buf), "STEAM_%d:%d:%u", GetEngineVersion() == Engine_CSGO ? 1 : 0, account & 1, account >>> 1);
		ReplaceString(line, sizeof(line), "{steam2}", buf);
		FormatEx(buf, sizeof(buf), "[U:1:%u]", account);
		ReplaceString(line, sizeof(line), "{steam3}", buf);
		FormatEx(buf, sizeof(buf), "%u", account);
		ReplaceString(line, sizeof(line), "{accountid}", buf);
	}
	strcopy(buf, sizeof(buf), c.name);
	CleanArg(buf, ARG_NAME_MAX);
	ReplaceString(line, sizeof(line), "{name}", buf);

	if (extra != null)
	{
		StringMapSnapshot snap = extra.Snapshot();
		char key[32], value[256], tag[40];
		for (int i = 0; i < snap.Length; i++)
		{
			snap.GetKey(i, key, sizeof(key));
			extra.GetString(key, value, sizeof(value));
			CleanArg(value, StrEqual(key, "reason") ? ARG_REASON_MAX : ARG_NAME_MAX);
			FormatEx(tag, sizeof(tag), "{%s}", key);
			ReplaceString(line, sizeof(line), tag, value);
		}
		delete snap;
	}
	DebugLog("action → %s", line);
	ServerCommand("%s", line);
	return Outcome_Done;
}

static Outcome Kick(Ctx c)
{
	if (c.client == 0)
	{
		return Outcome_Offline;
	}
	char reason[192];
	TextArg(c, "reason", reason, sizeof(reason), ARG_REASON_MAX);
	KickClient(c.client, "%s", reason[0] ? reason : "Kicked");
	return Outcome_Done;
}

static Outcome MessagePlayer(Ctx c)
{
	if (c.client == 0)
	{
		return Outcome_Offline;
	}
	char text[512];
	Arg(c, "text", text, sizeof(text));
	if (!text[0])
	{
		return Fail("invalid_args");
	}
	Chat(c.client, "%s", text);
	return Outcome_Done;
}

static Outcome Broadcast(Ctx c)
{
	char text[512];
	Arg(c, "text", text, sizeof(text));
	if (!text[0])
	{
		return Fail("invalid_args");
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			Chat(i, "%s", text);
		}
	}
	return Outcome_Done;
}

static Outcome Title(Ctx c)
{
	char title[128], subtitle[128];
	Arg(c, "title", title, sizeof(title));
	Arg(c, "subtitle", subtitle, sizeof(subtitle));
	if (!title[0] && !subtitle[0])
	{
		return Fail("invalid_args");
	}
	if (c.steam64[0])
	{
		if (c.client == 0)
		{
			return Outcome_Offline;
		}
		PrintCenterText(c.client, "%s%s%s", title, subtitle[0] ? "\n" : "", subtitle);
	}
	else
	{
		PrintCenterTextAll("%s%s%s", title, subtitle[0] ? "\n" : "", subtitle);
	}
	return Outcome_Done;
}

static Outcome Notify(Ctx c)
{
	if (c.client == 0)
	{
		return Outcome_Offline;
	}
	char title[128], text[384];
	Arg(c, "title", title, sizeof(title));
	Arg(c, "text", text, sizeof(text));
	if (!title[0] && !text[0])
	{
		return Fail("invalid_args");
	}
	if (title[0])
	{
		Chat(c.client, "{green}%s{default} %s", title, text);
	}
	else
	{
		Chat(c.client, "%s", text);
	}
	return Outcome_Done;
}

// "vip:gold" → VIP plugin, group "gold"; anything else → a SourceMod admin group (admins_groups.cfg / SQL groups),
// granted natively and re-applied on every join. Routing prefixes live in configs/flute_connect.cfg → group_routing.
static Outcome Group(Ctx c, bool add)
{
	char raw[64], group[64], target[16];
	Arg(c, "group", raw, sizeof(raw));
	if (!c.steam64[0] || !raw[0])
	{
		return Fail("invalid_args");
	}
	RouteGroup(raw, target, sizeof(target), group, sizeof(group));
	if (!group[0])
	{
		return Fail("invalid_args");
	}

	int until = 0;
	char iso[40];
	Arg(c, "expires_at", iso, sizeof(iso));
	if (iso[0])
	{
		until = ParseIso8601(iso);
		if (until <= 0)
		{
			return Fail("invalid_args");
		}
	}

	if (StrEqual(target, "vip"))
	{
		StringMap extra = new StringMap();
		extra.SetString("group", group);
		char seconds[16];
		IntToString(until > 0 ? (until - Now() > 1 ? until - Now() : 1) : 0, seconds, sizeof(seconds));
		extra.SetString("seconds", seconds);
		Outcome r = RunTemplate(add ? "vip_add" : "vip_remove", c, extra);
		delete extra;
		return r;
	}

	if (add && FindAdmGroup(group) == INVALID_GROUP_ID)
	{
		LogError("group.add: admin group '%s' does not exist on this server (admin_groups.cfg)", group);
		return Fail("invalid_args");
	}
	if (add && IsForbiddenGroup(FindAdmGroup(group)))
	{
		LogError("group.add: admin group '%s' has the root or rcon flag — refused (flute_allow_admin_groups 1 allows it)", group);
		return Fail("invalid_args");
	}
	JSONObject grants = State_Grants();
	JSONObject mine = grants.HasKey(c.steam64) ? view_as<JSONObject>(grants.Get(c.steam64)) : new JSONObject();
	if (add)
	{
		mine.SetInt(group, until);
	}
	else
	{
		mine.Remove(group);
	}
	grants.Set(c.steam64, mine);
	delete mine;
	State_Save();

	if (c.client > 0)
	{
		if (add)
		{
			ApplyGrants(c.client);
		}
		else
		{
			ServerCommand("sm_reloadadmins"); // SourceMod can't take one group away; the rebuild re-applies the rest
		}
	}
	return Outcome_Done;
}

void RouteGroup(const char[] raw, char[] target, int targetLen, char[] group, int groupLen)
{
	strcopy(group, groupLen, raw);
	Config_Get("group_routing", "default", target, targetLen, "admin");
	g_Kv.Rewind();
	if (g_Kv.JumpToKey("group_routing") && g_Kv.GotoFirstSubKey(false))
	{
		char prefix[32];
		do
		{
			g_Kv.GetSectionName(prefix, sizeof(prefix));
			if (!StrEqual(prefix, "default") && strncmp(raw, prefix, strlen(prefix), false) == 0)
			{
				g_Kv.GetString(NULL_STRING, target, targetLen);
				strcopy(group, groupLen, raw[strlen(prefix)]);
				break;
			}
		}
		while (g_Kv.GotoNextKey(false));
	}
	g_Kv.Rewind();
}

// The flags of a group can change after it was granted, so this is checked again on every join.
bool IsForbiddenGroup(GroupId gid)
{
	return !g_cvAllowAdminGroups.BoolValue && IsPrivilegedFlags(gid.GetFlags());
}

void ApplyGrants(int client)
{
	JSONObject grants = State_Grants();
	if (!grants.HasKey(g_SteamId[client]))
	{
		return;
	}
	JSONObject mine = view_as<JSONObject>(grants.Get(g_SteamId[client]));
	JSONObjectKeys keys = mine.Keys();
	char group[64];
	int now = Now();
	while (keys.ReadKey(group, sizeof(group)))
	{
		int until = mine.GetInt(group);
		GroupId gid = FindAdmGroup(group);
		if ((until == 0 || until > now) && gid != INVALID_GROUP_ID && !IsForbiddenGroup(gid))
		{
			AdminId admin = GetUserAdmin(client);
			if (admin == INVALID_ADMIN_ID)
			{
				admin = CreateAdmin(g_SteamId[client]);
				SetUserAdmin(client, admin, true);
			}
			admin.InheritGroup(gid);
		}
	}
	delete keys;
	delete mine;
}

static Outcome Economy(Ctx c, bool deposit)
{
	char amountStr[32], currency[32], route[16];
	Arg(c, "amount", amountStr, sizeof(amountStr));
	// JSON 12 and 12.5 and "12.50" are all valid money (PROTOCOL.md §1); RIPExt reads ints and reals separately.
	float amountF = amountStr[0] ? StringToFloat(amountStr) : c.args.GetFloat("amount");
	if (amountF == 0.0 && !amountStr[0] && c.args.HasKey("amount"))
	{
		amountF = float(c.args.GetInt("amount"));
	}
	int amount = RoundToFloor(amountF);
	if (amount <= 0)
	{
		return Fail("invalid_args");
	}
	Arg(c, "currency", currency, sizeof(currency));
	// currencies: site currency → route; route "exp" may use Levels Ranks natively, any route uses <route>_add/_take.
	Config_Get("currencies", currency[0] ? currency : "default", route, sizeof(route), currency[0] ? currency : "credits");

	char op[48];
	FormatEx(op, sizeof(op), "%s_%s", route, deposit ? "add" : "take");
	if (StrEqual(route, "exp") && !HasTemplate(op) && LevelsRanks())
	{
		if (c.client == 0)
		{
			return Outcome_Offline;
		}
		return LR_ChangeClientValue(c.client, deposit ? amount : -amount) ? Outcome_Done : Fail("levelsranks refused");
	}
	StringMap extra = new StringMap();
	IntToString(amount, amountStr, sizeof(amountStr));
	extra.SetString("amount", amountStr);
	Outcome r = RunTemplate(op, c, extra);
	delete extra;
	return r;
}

// Values every ban / comms line gets: {admin} is the site moderator ("Flute" when the site names none), {ref}
// the site's handle of the sanction ("" when it sent none). None of the built-in lines uses them: sm_ban, sm_gag
// and the rest take no admin argument and book the sanction on the console.
static StringMap SanctionValues(Ctx c, char[] ref, int refLen)
{
	char admin[65];
	TextArg(c, "admin", admin, sizeof(admin), ARG_NAME_MAX);
	TextArg(c, "ref", ref, refLen, ARG_NAME_MAX);
	StringMap extra = new StringMap();
	extra.SetString("admin", admin[0] ? admin : "Flute");
	extra.SetString("ref", ref);
	return extra;
}

// ban.apply: SourceBans++ / MaterialAdmin by command, otherwise SourceMod's BanClient/BanIdentity (basebans).
static Outcome Ban(Ctx c)
{
	if (!c.steam64[0])
	{
		return Fail("invalid_args");
	}
	char reason[192], ref[65];
	TextArg(c, "reason", reason, sizeof(reason), ARG_REASON_MAX);
	int seconds = ArgInt(c, "duration");
	int minutes = seconds <= 0 ? 0 : (seconds + 59) / 60;

	StringMap extra = SanctionValues(c, ref, sizeof(ref));
	char buf[16];
	IntToString(minutes, buf, sizeof(buf));
	extra.SetString("minutes", buf);
	// SourceBans++ opens a reason menu instead of banning when the reason is empty.
	extra.SetString("reason", reason[0] ? reason : "Flute");
	// Before the ban: the engine reports its own (OnBanClient / OnBanIdentity) while the native still runs.
	Echo_Expect(c.steam64, "ban", false, ref);
	Outcome r;
	if (c.client > 0 && HasTemplate("ban"))
	{
		r = RunTemplate("ban", c, extra);
	}
	else if (c.client == 0 && HasTemplate("ban_offline"))
	{
		r = RunTemplate("ban_offline", c, extra);
	}
	else if (c.client > 0)
	{
		r = BanClient(c.client, minutes, BANFLAG_AUTHID, reason, reason, "flute") ? Outcome_Done : Fail("ban refused (LAN server or no ban handler)");
	}
	else
	{
		char steam2[32];
		Steam2(c.steam64, steam2, sizeof(steam2));
		r = BanIdentity(steam2, minutes, BANFLAG_AUTHID, reason, "flute") ? Outcome_Done : Fail("ban refused (LAN server or no ban handler)");
	}
	delete extra;
	if (r != Outcome_Done)
	{
		Echo_Forget(c.steam64, "ban", false);
	}
	return r;
}

static Outcome Unban(Ctx c)
{
	if (!c.steam64[0])
	{
		return Fail("invalid_args");
	}
	char ref[65];
	StringMap extra = SanctionValues(c, ref, sizeof(ref));
	Echo_Expect(c.steam64, "ban", true, ref);
	Outcome r = Outcome_Done;
	if (HasTemplate("unban"))
	{
		r = RunTemplate("unban", c, extra);
	}
	else
	{
		char steam2[32];
		Steam2(c.steam64, steam2, sizeof(steam2));
		RemoveBan(steam2, BANFLAG_AUTHID, "flute");
	}
	delete extra;
	if (r != Outcome_Done)
	{
		Echo_Forget(c.steam64, "ban", true);
	}
	return r;
}

void Steam2(const char[] steam64, char[] out, int maxlen)
{
	int account = SteamId64ToAccountId(steam64);
	FormatEx(out, maxlen, "STEAM_%d:%d:%u", GetEngineVersion() == Engine_CSGO ? 1 : 0, account & 1, account >>> 1);
}

// comms.*: SourceComms++ / MaterialAdmin by command when installed (online players; offline ones wait for their
// join), otherwise a local block stored in the state file and enforced by this plugin.
static Outcome Block(Ctx c, const char[] type)
{
	if (!c.steam64[0])
	{
		return Fail("invalid_args");
	}
	char reason[192], ref[65];
	TextArg(c, "reason", reason, sizeof(reason), ARG_REASON_MAX);
	int seconds = ArgInt(c, "duration");
	StringMap extra = SanctionValues(c, ref, sizeof(ref));

	if (HasTemplate(type))
	{
		char buf[16];
		IntToString(seconds <= 0 ? 0 : (seconds + 59) / 60, buf, sizeof(buf));
		extra.SetString("minutes", buf);
		IntToString(seconds, buf, sizeof(buf));
		extra.SetString("seconds", buf);
		extra.SetString("reason", reason);
		Outcome r = RunTemplate(type, c, extra);
		delete extra;
		if (r == Outcome_Done)
		{
			Echo_Expect(c.steam64, type, false, ref);
		}
		return r;
	}
	delete extra;

	SetSanction(c.steam64, type, seconds <= 0 ? 0 : Now() + seconds, ref);
	if (c.client > 0)
	{
		EnforceSanctions(c.client);
	}
	return Outcome_Done;
}

static Outcome Unblock(Ctx c)
{
	if (!c.steam64[0])
	{
		return Fail("invalid_args");
	}
	char type[8];
	Arg(c, "type", type, sizeof(type));
	bool gag = !StrEqual(type, "mute");
	bool mute = !StrEqual(type, "gag");

	if (HasTemplate("ungag") || HasTemplate("unmute"))
	{
		char ref[65];
		StringMap extra = SanctionValues(c, ref, sizeof(ref));
		Outcome r = Outcome_Done;
		if (gag && HasTemplate("ungag"))
		{
			r = RunTemplate("ungag", c, extra);
			if (r == Outcome_Done)
			{
				Echo_Expect(c.steam64, "gag", true, ref);
			}
		}
		if (r == Outcome_Done && mute && HasTemplate("unmute"))
		{
			r = RunTemplate("unmute", c, extra);
			if (r == Outcome_Done)
			{
				Echo_Expect(c.steam64, "mute", true, ref);
			}
		}
		delete extra;
		return r;
	}

	if (gag) ClearSanction(c.steam64, "gag");
	if (mute) ClearSanction(c.steam64, "mute");
	if (c.client > 0)
	{
		EnforceSanctions(c.client);
	}
	return Outcome_Done;
}

// ---- local comms blocks ----


void SetSanction(const char[] steam64, const char[] type, int until, const char[] ref)
{
	JSONObject all = State_Sanctions();
	JSONObject mine = all.HasKey(steam64) ? view_as<JSONObject>(all.Get(steam64)) : new JSONObject();
	mine.SetInt(type, until);
	char refKey[16];
	FormatEx(refKey, sizeof(refKey), "%s_ref", type);
	if (ref[0])
	{
		mine.SetString(refKey, ref);
	}
	else
	{
		mine.Remove(refKey);
	}
	all.Set(steam64, mine);
	delete mine;
	State_Save();
}

void ClearSanction(const char[] steam64, const char[] type)
{
	JSONObject all = State_Sanctions();
	if (!all.HasKey(steam64))
	{
		return;
	}
	JSONObject mine = view_as<JSONObject>(all.Get(steam64));
	mine.Remove(type);
	char refKey[16];
	FormatEx(refKey, sizeof(refKey), "%s_ref", type);
	mine.Remove(refKey);
	if (mine.Size == 0)
	{
		all.Remove(steam64);
	}
	delete mine;
	State_Save();
}

bool SanctionActive(const char[] steam64, const char[] type)
{
	JSONObject all = State_Sanctions();
	if (!all.HasKey(steam64))
	{
		return false;
	}
	JSONObject mine = view_as<JSONObject>(all.Get(steam64));
	bool active = mine.HasKey(type) && (mine.GetInt(type) == 0 || mine.GetInt(type) > Now());
	delete mine;
	return active;
}

void EnforceSanctions(int client)
{
	g_Gagged[client] = SanctionActive(g_SteamId[client], "gag");
	bool muted = SanctionActive(g_SteamId[client], "mute");
	int flags = GetClientListeningFlags(client);
	SetClientListeningFlags(client, muted ? (flags | VOICE_MUTED) : (flags & ~VOICE_MUTED));
}

// 1 s tick: lift expired local blocks and grants.
void Actions_ExpireSanctions()
{
	static int last, lastPrune;
	int now = GetTime();
	if (now - last < 30)
	{
		return;
	}
	last = now;
	if (now - lastPrune > 3600)
	{
		lastPrune = now;
		State_Prune();
	}
	bool reloadAdmins;
	char steam[24], key[64];
	JSONObject lists[2];
	lists[0] = State_Sanctions();
	lists[1] = State_Grants();
	for (int l = 0; l < 2; l++)
	{
		ArrayList expired = new ArrayList(ByteCountToCells(96));
		JSONObjectKeys owners = lists[l].Keys();
		while (owners.ReadKey(steam, sizeof(steam)))
		{
			JSONObject mine = view_as<JSONObject>(lists[l].Get(steam));
			JSONObjectKeys keys = mine.Keys();
			while (keys.ReadKey(key, sizeof(key)))
			{
				if (l == 0 && StrContains(key, "_ref") != -1)
				{
					continue;
				}
				int until = mine.GetInt(key);
				if (until > 0 && until <= Now())
				{
					char pair[96];
					FormatEx(pair, sizeof(pair), "%s|%s", steam, key);
					expired.PushString(pair);
				}
			}
			delete keys;
			delete mine;
		}
		delete owners;

		for (int i = 0; i < expired.Length; i++)
		{
			char pair[96], parts[2][64];
			expired.GetString(i, pair, sizeof(pair));
			ExplodeString(pair, "|", parts, 2, 64);
			JSONObject mine = view_as<JSONObject>(lists[l].Get(parts[0]));
			mine.Remove(parts[1]);
			if (l == 0)
			{
				FormatEx(key, sizeof(key), "%s_ref", parts[1]);
				mine.Remove(key);
			}
			if (mine.Size == 0)
			{
				lists[l].Remove(parts[0]);
			}
			delete mine;
			int client = FindClientBySteamId(parts[0]);
			if (client > 0)
			{
				if (l == 0) EnforceSanctions(client); else reloadAdmins = true;
			}
		}
		if (expired.Length > 0)
		{
			State_Save();
		}
		delete expired;
	}
	if (reloadAdmins)
	{
		ServerCommand("sm_reloadadmins");
	}
}

public Action OnClientSayCommand(int client, const char[] command, const char[] sArgs)
{
	if (client > 0 && g_Gagged[client] && sArgs[0] != '!' && sArgs[0] != '/')
	{
		return Plugin_Handled;
	}
	Events_Chat(client, sArgs);
	return Plugin_Continue;
}

// ---- chat output ----

void Chat(int client, const char[] fmt, any ...)
{
	char text[512], prefix[64], line[640];
	SetGlobalTransTarget(client);
	VFormat(text, sizeof(text), fmt, 3);
	g_cvPrefix.GetString(prefix, sizeof(prefix));
	FormatEx(line, sizeof(line), " %s %s", prefix, text);   // leading space: CS:GO drops the first colour otherwise
	ReplaceString(line, sizeof(line), "{default}", "\x01");
	ReplaceString(line, sizeof(line), "{green}", "\x04");
	ReplaceString(line, sizeof(line), "{olive}", "\x05");
	PrintToChat(client, "%s", line);
}
