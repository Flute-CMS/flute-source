// ConVars (cfg/sourcemod/flute_connect.cfg, written by AutoExecConfig) + configs/flute_connect.cfg (KeyValues:
// command names, integrations, templates, routing). sm_flute_setup rewrites the two lines in the .cfg.



void Config_Init()
{
	g_cvUrl = CreateConVar("flute_url", "", "Flute site root, e.g. https://example.com (the plugin appends /api/v1/link/...)", FCVAR_PROTECTED);
	g_cvToken = CreateConVar("flute_token", "", "Server token from Admin → Servers → GameLink (flute_srv_...)", FCVAR_PROTECTED | FCVAR_DONTRECORD);
	g_cvAllowHttp = CreateConVar("flute_allow_http", "0", "Allow an http:// site URL (only for a site on this machine or a network you trust)", _, true, 0.0, true, 1.0);
	g_cvAllowAdminGroups = CreateConVar("flute_allow_admin_groups", "0", "Let the site grant admin groups with the root (z) or rcon (m) flag", _, true, 0.0, true, 1.0);
	g_cvAllowRaw = CreateConVar("flute_allow_raw", "0", "Run raw console commands sent by the site (0 = structured actions only)", _, true, 0.0, true, 1.0);
	g_cvTimeout = CreateConVar("flute_http_timeout", "10", "HTTP timeout, seconds", _, true, 2.0, true, 60.0);
	g_cvEvents = CreateConVar("flute_events", "player.join,player.quit,player.death,round.end,map.start", "Game events sent to the site (also available: chat.message)");
	g_cvStats = CreateConVar("flute_stats", "1", "Send player.stats (shots, hits, damage, MVPs, bombs, hostages, teamkills, suicides) at round end, on leave and on map change", _, true, 0.0, true, 1.0);
	g_cvPrefix = CreateConVar("flute_chat_prefix", "{green}[Flute]{default}", "Chat prefix; tags {default} {green} {olive}");
	g_cvDebug = CreateConVar("flute_debug", "0", "Log every request and command", _, true, 0.0, true, 1.0);
	AutoExecConfig(true, "flute_connect");
	Config_Load();
}

void Config_Load()
{
	delete g_Kv;
	g_Kv = new KeyValues("FluteConnect");
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "configs/flute_connect.cfg");
	if (FileExists(path) && !g_Kv.ImportFromFile(path))
	{
		LogError("%s is not valid KeyValues — using defaults", path);
	}
	g_Kv.GetString("command_blacklist", g_Blacklist, sizeof(g_Blacklist),
		"sv_password,quit,exit,_restart,restart,killserver,writeid,writeip");
}

// True with the reason in problem while the plugin cannot talk to the site.
bool Config_Problem(char[] problem, int maxlen)
{
	char url[256], token[128];
	g_cvUrl.GetString(url, sizeof(url));
	g_cvToken.GetString(token, sizeof(token));
	TrimString(url);
	if (!url[0] || !token[0])
	{
		strcopy(problem, maxlen, "not configured: sm_flute_setup <url> <token> in the server console");
		return true;
	}
	return SiteUrlProblem(url, g_cvAllowHttp.BoolValue, "flute_allow_http", problem, maxlen);
}

bool Config_IsReady()
{
	char problem[128];
	return !Config_Problem(problem, sizeof(problem));
}

// configs/flute_connect.cfg → section/key, with a default.
void Config_Get(const char[] section, const char[] key, char[] out, int maxlen, const char[] def = "")
{
	strcopy(out, maxlen, def);
	g_Kv.Rewind();
	if (g_Kv.JumpToKey(section))
	{
		g_Kv.GetString(key, out, maxlen, def);
	}
	g_Kv.Rewind();
}

// "auto" (on when the plugin's library is loaded), "on", "off".
bool Config_Integration(const char[] name, const char[] library)
{
	char mode[8];
	Config_Get("integrations", name, mode, sizeof(mode), "auto");
	if (StrEqual(mode, "on", false))
	{
		return true;
	}
	if (StrEqual(mode, "off", false))
	{
		return false;
	}
	return LibraryExists(library);
}

void DebugLog(const char[] fmt, any ...)
{
	if (!g_cvDebug.BoolValue)
	{
		return;
	}
	char buf[1024];
	VFormat(buf, sizeof(buf), fmt, 2);
	LogMessage("[debug] %s", buf);
}

public Action Cmd_Setup(int client, int args)
{
	// Console and RCON only: an in-game admin could point the plugin at a site of their own and collect the token.
	if (client != 0)
	{
		ReplyToCommand(client, "[Flute] sm_flute_setup runs only in the server console");
		return Plugin_Handled;
	}
	if (args < 2)
	{
		ReplyToCommand(client, "%t", "Setup usage");
		return Plugin_Handled;
	}
	char url[256], token[128];
	GetCmdArg(1, url, sizeof(url));
	GetCmdArg(2, token, sizeof(token));
	TrimString(url);
	TrimString(token);
	int len = strlen(url);
	while (len > 0 && url[len - 1] == '/')
	{
		url[--len] = 0;
	}
	char problem[128];
	if (SiteUrlProblem(url, g_cvAllowHttp.BoolValue, "flute_allow_http", problem, sizeof(problem)))
	{
		ReplyToCommand(client, "[Flute] %s", problem);
		return Plugin_Handled;
	}
	if (FindCharInString(token, '"') != -1 || FindCharInString(token, ' ') != -1 || strlen(token) < 16)
	{
		ReplyToCommand(client, "[Flute] invalid token");
		return Plugin_Handled;
	}
	if (StrContains(token, "flute_srv_") != 0)
	{
		ReplyToCommand(client, "[Flute] warning: server tokens normally start with flute_srv_");
	}

	g_cvUrl.SetString(url);
	g_cvToken.SetString(token);
	char path[PLATFORM_MAX_PATH] = "cfg/sourcemod/flute_connect.cfg";
	if (!RewriteCfg(path, url, token))
	{
		ReplyToCommand(client, "[Flute] could not write %s — set flute_url/flute_token there by hand", path);
	}
	ReplyToCommand(client, "[Flute] saved to %s, connecting to %s", path, url);
	Sync_Schedule(0.1);
	return Plugin_Handled;
}

// Replaces the flute_url / flute_token lines, keeps every other line and comment.
bool RewriteCfg(const char[] path, const char[] url, const char[] token)
{
	ArrayList lines = new ArrayList(ByteCountToCells(512));
	File f = OpenFile(path, "r");
	bool haveUrl, haveToken;
	char line[512];
	if (f != null)
	{
		while (f.ReadLine(line, sizeof(line)))
		{
			TrimString(line);
			if (StrContains(line, "flute_url ") == 0 || StrContains(line, "flute_url\t") == 0 || StrEqual(line, "flute_url"))
			{
				Format(line, sizeof(line), "flute_url \"%s\"", url);
				haveUrl = true;
			}
			else if (StrContains(line, "flute_token ") == 0 || StrContains(line, "flute_token\t") == 0 || StrEqual(line, "flute_token"))
			{
				Format(line, sizeof(line), "flute_token \"%s\"", token);
				haveToken = true;
			}
			lines.PushString(line);
		}
		delete f;
	}
	if (!haveUrl)
	{
		Format(line, sizeof(line), "flute_url \"%s\"", url);
		lines.PushString(line);
	}
	if (!haveToken)
	{
		Format(line, sizeof(line), "flute_token \"%s\"", token);
		lines.PushString(line);
	}

	char tmp[PLATFORM_MAX_PATH];
	Format(tmp, sizeof(tmp), "%s.tmp", path);
	File out = OpenFile(tmp, "w");
	if (out == null)
	{
		delete lines;
		return false;
	}
	for (int i = 0; i < lines.Length; i++)
	{
		lines.GetString(i, line, sizeof(line));
		out.WriteLine("%s", line);
	}
	delete out;
	delete lines;
	DeleteFile(path);
	return RenameFile(path, tmp);
}
