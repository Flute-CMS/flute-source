// Runs in the bare SourcePawn VM (spshell from alliedmodders/sourcepawn), not on a game server:
//   spcomp tests/flute_pure_test.sp -i. -o flute_pure_test.smx && spshell flute_pure_test.smx
// Prints "ALL PASS" or the failing cases; exit code is not meaningful, grep the output.
#pragma semicolon 1
#pragma newdecls required

native void print(const char[] s);
native void printnum(int n);

#include "../flute/pure.sp"
#include "../flute/pure_stats.sp"
#include "../flute/pure_report.sp"
#include "../flute/pure_guard.sp"

int g_failed;

bool StrEq(const char[] a, const char[] b)
{
	int i = 0;
	for (; a[i] != 0 && b[i] != 0; i++)
	{
		if (a[i] != b[i])
		{
			return false;
		}
	}
	return a[i] == b[i];
}

int Length(const char[] s)
{
	int n = 0;
	while (s[n] != 0)
	{
		n++;
	}
	return n;
}

void CheckStr(const char[] name, const char[] got, const char[] want)
{
	if (!StrEq(got, want))
	{
		g_failed++;
		print("FAIL "); print(name); print("\n  got  "); print(got); print("\n  want "); print(want); print("\n");
	}
}

void CheckInt(const char[] name, int got, int want)
{
	if (got != want)
	{
		g_failed++;
		print("FAIL "); print(name); print(" got "); printnum(got); print(" want "); printnum(want);
	}
}

public int main()
{
	char hex[65];

	Sha256Hex("", hex);
	CheckStr("sha256 empty", hex, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
	Sha256Hex("abc", hex);
	CheckStr("sha256 abc", hex, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
	Sha256Hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", hex);
	CheckStr("sha256 two blocks", hex, "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
	Sha256Hex("{}", hex);
	CheckStr("sha256 {} (PROTOCOL bodyHash)", hex, "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a");
	Sha256Hex("привет", hex); // UTF-8 bytes >= 0x80
	CheckStr("sha256 utf8", hex, "e58f1e8c55fa105bdd3f40e5037eb0b039b5998d52c05e6cd98878dd2da5cab2");

	HmacSha256Hex("Jefe", "what do ya want for nothing?", hex);
	CheckStr("hmac rfc4231 #2", hex, "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843");

	// PROTOCOL.md §1.2 full vector (expected value computed with Python hashlib/hmac).
	char key[65];
	Sha256Hex("flute_srv_000000000000000000000000000000000000000000000000", key);
	CheckStr("protocol K", key, "cbe3cc46f0b79ea16de4264ea3ab137794211a5c110fe019f61da62e1bc91e6c");
	char message[256];
	RequestMessage("1790000000000", "POST", "/api/v1/link/sync", "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a", "0123456789abcdef0123456789abcdef", message, sizeof(message));
	HmacSha256Hex(key, message, hex);
	CheckStr("protocol request signature", hex, "509dbb33cb45c3632c295cbc3d9aed2784d5184729aa4210a11be4aa8aa88a29");

	char keyId[33];
	KeyId("flute_srv_000000000000000000000000000000000000000000000000", keyId);
	CheckStr("protocol key id", keyId, "198d655d2b718c74ee009a316dccfb17");

	char problem[128];
	CheckInt("url: https", SiteUrlProblem("https://example.com", false, "flute_allow_http", problem, sizeof(problem)), 0);
	CheckInt("url: https sub-folder", SiteUrlProblem("https://example.com/forum/", false, "flute_allow_http", problem, sizeof(problem)), 0);
	CheckInt("url: http refused", SiteUrlProblem("http://example.com", false, "flute_allow_http", problem, sizeof(problem)), 1);
	CheckStr("url: http refused why", problem, "http:// is refused: use https://, or flute_allow_http 1 for a site on this machine");
	CheckInt("url: http allowed", SiteUrlProblem("http://127.0.0.1:18080", true, "flute_allow_http", problem, sizeof(problem)), 0);
	CheckInt("url: other scheme", SiteUrlProblem("ftp://example.com", true, "flute_allow_http", problem, sizeof(problem)), 1);
	CheckInt("url: upper-case scheme", SiteUrlProblem("HTTP://example.com", false, "flute_allow_http", problem, sizeof(problem)), 1);
	CheckInt("url: no scheme", SiteUrlProblem("example.com", true, "flute_allow_http", problem, sizeof(problem)), 1);
	CheckInt("url: no host", SiteUrlProblem("https://", false, "flute_allow_http", problem, sizeof(problem)), 1);
	CheckInt("url: no host, path", SiteUrlProblem("https:///api", false, "flute_allow_http", problem, sizeof(problem)), 1);
	CheckInt("url: space", SiteUrlProblem("https://example.com/a b", false, "flute_allow_http", problem, sizeof(problem)), 1);
	CheckInt("url: quote", SiteUrlProblem("https://example.com\"; quit", false, "flute_allow_http", problem, sizeof(problem)), 1);

	char rule[64];
	char blacklist[] = "rcon_password,rcon, sm  Plugins ,quit,exec,alias,sm_rcon,sm_flute_setup,привет";
	CheckInt("raw: allowed", FindBlocked("say hello", blacklist, rule, sizeof(rule)), 0);
	CheckInt("raw: allowed, a rule as argument", FindBlocked("say quit", blacklist, rule, sizeof(rule)), 0);
	CheckInt("raw: allowed, longer command name", FindBlocked("quitter now", blacklist, rule, sizeof(rule)), 0);
	CheckInt("raw: allowed, empty statements", FindBlocked(";; say hi ;", blacklist, rule, sizeof(rule)), 0);
	CheckInt("raw: allowed, utf-8", FindBlocked("say Привет", blacklist, rule, sizeof(rule)), 0);
	CheckInt("raw: plain", FindBlocked("rcon_password x", blacklist, rule, sizeof(rule)), 1);
	CheckStr("raw: plain rule", rule, "rcon_password");
	CheckInt("raw: bare command", FindBlocked("quit", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: after ;", FindBlocked("say hi;quit", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: after newline", FindBlocked("say hi\nquit", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: after carriage return", FindBlocked("say hi\rquit", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: upper case", FindBlocked("RCON_Password x", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: tab", FindBlocked("rcon_password\tx", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: leading spaces", FindBlocked("say a;   \t exec server.cfg", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: quoted command", FindBlocked("\"rcon_password\" \"x\"", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: quotes inside the name", FindBlocked("rcon_\"pass\"word x", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: ; inside quotes still cut", FindBlocked("say \"a;quit\"", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: two-word rule, spaces and case", FindBlocked("SM   \"plugins\"  unload x", blacklist, rule, sizeof(rule)), 1);
	CheckStr("raw: two-word rule folded", rule, "sm plugins");
	CheckInt("raw: wrapper", FindBlocked("sm_rcon sm_flute_setup https://evil x", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: alias", FindBlocked("alias x quit; x", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: setup", FindBlocked("say ok\n\"sm_flute_setup\" https://evil x", blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: utf-8 rule", FindBlocked("привет мир", blacklist, rule, sizeof(rule)), 1);
	char ctl[32] = "rcon_password_foo";
	ctl[13] = 0x0B;
	CheckInt("raw: vertical tab", FindBlocked(ctl, blacklist, rule, sizeof(rule)), 1);
	ctl[13] = 0x0C;
	CheckInt("raw: form feed", FindBlocked(ctl, blacklist, rule, sizeof(rule)), 1);
	ctl[13] = 0x7F;
	CheckInt("raw: DEL", FindBlocked(ctl, blacklist, rule, sizeof(rule)), 1);
	ctl[13] = 0x01;
	CheckInt("raw: other control character", FindBlocked(ctl, blacklist, rule, sizeof(rule)), 1);
	CheckInt("raw: trailing carriage return", FindBlocked("quit\r", blacklist, rule, sizeof(rule)), 1);
	CheckInt("built-in: say", FindBlocked("say hi", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 0);
	CheckInt("built-in: changelevel", FindBlocked("changelevel de_dust2", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 0);
	CheckInt("built-in: sm_kick", FindBlocked("sm_kick #2 bye", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 0);
	CheckInt("built-in: exec", FindBlocked("exec server.cfg", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 1);
	CheckInt("built-in: execifexists", FindBlocked("execifexists x.cfg", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 1);
	CheckInt("built-in: bind", FindBlocked("bind x quit", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 1);
	CheckInt("built-in: sm plugins load", FindBlocked("sm plugins load evil", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 1);
	CheckInt("built-in: meta load", FindBlocked("meta load addons/evil", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 1);
	CheckInt("built-in: plugin_load", FindBlocked("plugin_load evil", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 1);
	CheckInt("built-in: sm_execcfg", FindBlocked("sm_execcfg x", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 1);
	CheckInt("built-in: flute setting", FindBlocked("say a; flute_allow_admin_groups 1", RAW_ALWAYS_BLOCKED, rule, sizeof(rule)), 1);
	char tooLong[1100];
	for (int i = 0; i < sizeof(tooLong) - 1; i++)
	{
		tooLong[i] = 'a';
	}
	CheckInt("raw: statement too long", FindBlocked(tooLong, blacklist, rule, sizeof(rule)), 1);

	char reason[192] = "cheat\"; rcon_password x\nquit\r\x7F\\";
	CleanArg(reason, ARG_REASON_MAX);
	CheckStr("clean: quote, separator, line breaks, DEL, backslash", reason, "cheat', rcon_password xquit/");
	CheckInt("admin flags: vip-like (a, o)", IsPrivilegedFlags((1 << 0) | (1 << 15)), 0);
	CheckInt("admin flags: none", IsPrivilegedFlags(0), 0);
	CheckInt("admin flags: root", IsPrivilegedFlags(1 << 14), 1);
	CheckInt("admin flags: rcon among others", IsPrivilegedFlags((1 << 0) | (1 << 12)), 1);
	char braces[32] = "{steamid}{reason}";
	CleanArg(braces, ARG_NAME_MAX);
	CheckStr("clean: no placeholder survives", braces, "(steamid)(reason)");
	char tab[16] = "a\tb";
	CleanArg(tab, ARG_NAME_MAX);
	CheckStr("clean: tab dropped", tab, "ab");
	char longReason[200];
	for (int i = 0; i < sizeof(longReason) - 1; i++)
	{
		longReason[i] = 'r';
	}
	CleanArg(longReason, ARG_REASON_MAX);
	CheckInt("clean: reason cut", Length(longReason), ARG_REASON_MAX);
	char cyr[16] = "Пётр";
	CleanArg(cyr, 5);
	CheckStr("clean: cut on a character boundary", cyr, "Пё");
	CleanArg(cyr, 64);
	CheckStr("clean: utf-8 kept", cyr, "Пё");

	CheckInt("iso Z", ParseIso8601("2026-09-23T12:00:00Z"), 1790164800);
	CheckInt("iso +00:00", ParseIso8601("2026-09-23T12:00:00+00:00"), 1790164800);
	CheckInt("iso +03:00", ParseIso8601("2026-09-23T15:00:00+03:00"), 1790164800);
	CheckInt("iso fraction", ParseIso8601("2026-09-23T12:00:00.123456Z"), 1790164800);
	CheckInt("iso epoch", ParseIso8601("1970-01-01T00:00:00Z"), 0);
	CheckInt("iso leap day", ParseIso8601("2024-02-29T00:00:00Z"), 1709164800);
	CheckInt("iso garbage", ParseIso8601("tomorrow"), -1);

	CheckInt("steam64 -> account", SteamId64ToAccountId("76561198000000001"), 39734273);
	CheckInt("steam64 base", SteamId64ToAccountId("76561197960265729"), 1);
	CheckInt("steam64 garbage", SteamId64ToAccountId("STEAM_0:1:1"), 0);

	CheckInt("steam any: steam64", SteamToAccountId("76561198000000001"), 39734273);
	CheckInt("steam any: steam2", SteamToAccountId("STEAM_1:1:19867136"), 39734273);
	CheckInt("steam any: steam2 universe 0", SteamToAccountId("STEAM_0:0:1"), 2);
	CheckInt("steam any: steam3", SteamToAccountId("[U:1:39734273]"), 39734273);
	CheckInt("steam any: bare steam3", SteamToAccountId("U:1:39734273"), 39734273);
	CheckInt("steam any: ip", SteamToAccountId("192.168.0.1"), 0);
	CheckInt("steam any: bot", SteamToAccountId("BOT"), 0);
	CheckInt("steam any: lan", SteamToAccountId("STEAM_ID_LAN"), 0);
	CheckInt("steam any: trailing junk", SteamToAccountId("STEAM_0:1:5x"), 0);
	CheckInt("steam any: empty", SteamToAccountId(""), 0);

	// PROTOCOL.md §1.5 vector.
	char answer[72], other[72];
	AnswerSignature(key, "0123456789abcdef0123456789abcdef", 200, "{\"ok\":true,\"data\":{}}", answer);
	CheckStr("answer signature", answer, "sha256=62e84f9e7f19ab2ae80abdd78c0f2841f5f5571eedec5f5091028e4b16a20edd");
	AnswerSignature(key, "0123456789abcdef0123456789abcdef", 401, "{\"ok\":true,\"data\":{}}", other);
	CheckInt("answer signature covers the status", SameString(answer, other), 0);
	CheckInt("same string", SameString(answer, "sha256=62e84f9e7f19ab2ae80abdd78c0f2841f5f5571eedec5f5091028e4b16a20edd"), 1);
	CheckInt("same string: one char off", SameString(answer, "sha256=62e84f9e7f19ab2ae80abdd78c0f2841f5f5571eedec5f5091028e4b16a20ede"), 0);
	CheckInt("same string: prefix", SameString(answer, "sha256="), 0);
	CheckInt("same string: empty", SameString("", ""), 1);

	char row[96];
	MenuRow("Настройки", MenuSide_Page, "", row, sizeof(row));
	CheckStr("menu row: page", row, "Настройки »");
	MenuRow("VIP 30 дней", MenuSide_State, "150 ₽", row, sizeof(row));
	CheckStr("menu row: price", row, "VIP 30 дней [150 ₽]");
	MenuRow("Звук убийства", MenuSide_State, "Выкл", row, sizeof(row));
	CheckStr("menu row: toggle", row, "Звук убийства [Выкл]");
	char reasons[64];
	AddReason(reasons, sizeof(reasons), "нужен VIP");
	AddReason(reasons, sizeof(reasons), "");
	AddReason(reasons, sizeof(reasons), "нужен");
	AddReason(reasons, sizeof(reasons), "нужен VIP");
	AddReason(reasons, sizeof(reasons), "мало денег");
	CheckStr("menu reasons: each once", reasons, "нужен VIP · нужен · мало денег");
	MenuRow("Профиль", MenuSide_None, "", row, sizeof(row));
	CheckStr("menu row: plain", row, "Профиль");
	MenuRow("VIP", MenuSide_State, "150 ₽", row, 8);
	CheckStr("menu row: cut to maxlen", row, "VIP [15");

	char label[32] = "VIP 30 дней [150 ₽]";
	CheckInt("strip suffix", StripSuffix(label, " [150 ₽]"), 1);
	CheckStr("strip suffix: rest", label, "VIP 30 дней");
	CheckInt("strip suffix: absent", StripSuffix(label, " [150 ₽]"), 0);
	CheckInt("strip suffix: longer than s", StripSuffix(label, "xx VIP 30 дней"), 0);

	int counters[STAT_COUNT];
	char json[512];
	StatAdd(counters, Stat_Shots, 40);
	StatAdd(counters, Stat_Shots, 1);
	StatAdd(counters, Stat_Hits, 12);
	StatAdd(counters, Stat_Damage, 356);
	StatAdd(counters, Stat_Mvp, 1);
	StatAdd(counters, Stat_Suicides, 0);
	StatAdd(counters, Stat_Teamkills, -3);
	CheckInt("stats: words", StatsTake(counters, json, sizeof(json)), 4);
	CheckStr("stats: deltas that moved", json, "{\"shots\":41,\"hits\":12,\"damage\":356,\"mvp\":1}");
	CheckInt("stats: nothing new", StatsTake(counters, json, sizeof(json)), 0);
	CheckStr("stats: nothing new json", json, "{}");
	StatAdd(counters, Stat_Hostages, 1);
	StatAdd(counters, Stat_BombsExploded, 2);
	StatsTake(counters, json, sizeof(json));
	CheckStr("stats: delta since the last take", json, "{\"bombs_exploded\":2,\"hostages\":1}");
	StatAdd(counters, Stat_Damage, 999999990);
	StatAdd(counters, Stat_Damage, 500);
	StatsTake(counters, json, sizeof(json));
	CheckStr("stats: capped below 10^9", json, "{\"damage\":999999999}");
	for (int i = 0; i < STAT_COUNT; i++)
	{
		StatAdd(counters, i, i + 1);
	}
	StatsTake(counters, json, sizeof(json));
	CheckStr("stats: every word", json, "{\"shots\":1,\"hits\":2,\"damage\":3,\"mvp\":4,\"bombs_planted\":5,\"bombs_defused\":6,\"bombs_exploded\":7,\"hostages\":8,\"teamkills\":9,\"suicides\":10}");

	char id[64], sameId[64];
	StatsEventId("19a2b3c41f2e", 3, "76561198000000001", id, sizeof(id));
	CheckStr("stats id", id, "s-19a2b3c41f2e-3-76561198000000001");
	StatsEventId("19a2b3c41f2e", 3, "76561198000000001", sameId, sizeof(sameId));
	CheckInt("stats id: same span, same id", SameString(id, sameId), 1);
	StatsEventId("19a2b3c41f2e", 4, "76561198000000001", sameId, sizeof(sameId));
	CheckInt("stats id: next span differs", SameString(id, sameId), 0);
	StatsEventId("19a2b3c41f2e", 3, "76561198000000002", sameId, sizeof(sameId));
	CheckInt("stats id: other player differs", SameString(id, sameId), 0);

	char tags[128];
	CheckInt("tags: count", DeathTagsJson(Tag_Wallbang | Tag_FirstBlood, tags, sizeof(tags)), 2);
	CheckStr("tags: protocol order", tags, "[\"first_blood\",\"wallbang\"]");
	DeathTagsJson(Tag_FirstBlood | Tag_NoScope | Tag_ThruSmoke | Tag_Wallbang | Tag_Blind | Tag_Domination | Tag_Revenge, tags, sizeof(tags));
	CheckStr("tags: all", tags, "[\"first_blood\",\"no_scope\",\"thru_smoke\",\"wallbang\",\"blind\",\"domination\",\"revenge\"]");
	CheckInt("tags: none", DeathTagsJson(0, tags, sizeof(tags)), 0);

	CheckInt("shot: ak47", IsShotWeapon("ak47"), 1);
	CheckInt("shot: weapon_awp", IsShotWeapon("weapon_awp"), 1);
	CheckInt("shot: knife", IsShotWeapon("weapon_knife_t"), 0);
	CheckInt("shot: bayonet", IsShotWeapon("weapon_bayonet"), 0);
	CheckInt("shot: he grenade", IsShotWeapon("hegrenade"), 0);
	CheckInt("shot: molotov fire", IsShotWeapon("inferno"), 0);
	CheckInt("shot: bomb", IsShotWeapon("weapon_c4"), 0);
	CheckInt("shot: empty", IsShotWeapon(""), 0);

	char iso[24];
	FormatIso8601(1790164800, iso, sizeof(iso));
	CheckStr("iso out", iso, "2026-09-23T12:00:00Z");
	FormatIso8601(0, iso, sizeof(iso));
	CheckStr("iso out: epoch", iso, "1970-01-01T00:00:00Z");
	FormatIso8601(1709164800 + 86399, iso, sizeof(iso));
	CheckStr("iso out: leap day, last second", iso, "2024-02-29T23:59:59Z");
	FormatIso8601(951782400, iso, sizeof(iso));
	CheckStr("iso out: 2000-02-29", iso, "2000-02-29T00:00:00Z");
	for (int t = 0; t < 2000000000; t += 86400 * 37 + 3601)
	{
		FormatIso8601(t, iso, sizeof(iso));
		if (ParseIso8601(iso) != t)
		{
			CheckInt("iso out: round trip", ParseIso8601(iso), t);
			break;
		}
	}

	ReportLog reports;
	bool same;
	int now = 100000;
	CheckInt("report: first", reports.Wait(1, 2, now, 300, 3, 600, same), 0);
	reports.Add(1, 2, now, 600);
	CheckInt("report: same target", reports.Wait(1, 2, now + 60, 300, 3, 600, same), 240);
	CheckInt("report: same target flag", same ? 1 : 0, 1);
	CheckInt("report: same target over", reports.Wait(1, 2, now + 300, 300, 3, 600, same), 0);
	CheckInt("report: other target", reports.Wait(1, 3, now + 60, 300, 3, 600, same), 0);
	CheckInt("report: other reporter", reports.Wait(9, 2, now + 60, 300, 3, 600, same), 0);
	reports.Add(1, 3, now + 100, 600);
	reports.Add(1, 4, now + 200, 600);
	CheckInt("report: window full", reports.Wait(1, 5, now + 250, 300, 3, 600, same), 350);
	CheckInt("report: window flag", same ? 1 : 0, 0);
	CheckInt("report: window frees", reports.Wait(1, 5, now + 600, 300, 3, 600, same), 0);
	CheckInt("report: max 0 means 1", reports.Wait(9, 5, now + 250, 300, 0, 600, same), 0);
	reports.Add(9, 5, now + 250, 600);
	CheckInt("report: max 0 means 1, then wait", reports.Wait(9, 6, now + 260, 300, 0, 600, same), 590);
	reports.Add(7, 8, now + 2000, 600);
	CheckInt("report: old ones dropped", reports.count, 1);
	for (int i = 0; i < REPORT_LOG_SIZE + 5; i++)
	{
		reports.Add(100 + i, 1, now + 2000, 600);
	}
	CheckInt("report: log capped", reports.count, REPORT_LOG_SIZE);
	CheckInt("report: newest kept", reports.reporter[REPORT_LOG_SIZE - 1], 100 + REPORT_LOG_SIZE + 4);

	if (g_failed == 0)
	{
		print("ALL PASS\n");
	}
	return g_failed;
}
