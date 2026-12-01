// Player commands: !link CODE, !balance, !login, !menu, !settings, !report (PROTOCOL.md §6.2, §7, §8).
// Names are configurable in configs/flute_connect.cfg → "commands" (comma-separated, registered at plugin start).


void Account_Init()
{
	RegisterNames("link", "sm_link", Cmd_Link);
	RegisterNames("balance", "sm_balance", Cmd_Balance);
	RegisterNames("login", "sm_login", Cmd_Login);
	RegisterNames("menu", "sm_menu,sm_flute", Cmd_Menu);
	RegisterNames("settings", "sm_settings", Cmd_Settings);
	RegisterNames("report", "sm_report", Cmd_Report);
}

static void RegisterNames(const char[] key, const char[] def, ConCmd callback)
{
	char list[256], names[8][64];
	Config_Get("commands", key, list, sizeof(list), def);
	int count = ExplodeString(list, ",", names, sizeof(names), sizeof(names[]));
	for (int i = 0; i < count; i++)
	{
		TrimString(names[i]);
		if (names[i][0])
		{
			RegConsoleCmd(names[i], callback);
		}
	}
}

// Common guard: in game, has a Steam ID, plugin configured, not spamming (accounts/* is 60/min per server).
static bool Ready(int client)
{
	if (client == 0)
	{
		ReplyToCommand(client, "[Flute] in-game only");
		return false;
	}
	if (!g_SteamId[client][0])
	{
		Chat(client, "%t", "No Steam ID");
		return false;
	}
	if (!Config_IsReady())
	{
		Chat(client, "%t", "Not configured");
		return false;
	}
	if (GetGameTime() < g_AccountBusyUntil[client])
	{
		Chat(client, "%t", "Cooldown");
		return false;
	}
	g_AccountBusyUntil[client] = GetGameTime() + 3.0;
	return true;
}

public Action Cmd_Link(int client, int args)
{
	if (!Ready(client))
	{
		return Plugin_Handled;
	}
	char code[32];
	GetCmdArg(1, code, sizeof(code));
	TrimString(code);
	if (!code[0])
	{
		g_AccountBusyUntil[client] = 0.0;
		Chat(client, "%t", "Link usage");
		return Plugin_Handled;
	}
	char name[MAX_NAME_LENGTH];
	GetClientName(client, name, sizeof(name));
	JSONObject body = new JSONObject();
	JSONObject id = IdentityJson(g_SteamId[client]);
	body.Set("identity", id);
	delete id;
	body.SetString("name", name);
	body.SetString("code", code);
	Api("POST", "/accounts/link", body, OnLinked, GetClientUserId(client));
	delete body;
	return Plugin_Handled;
}

public void OnLinked(HTTPResponse response, int userid, const char[] error)
{
	int client = GetClientOfUserId(userid);
	char code[64], message[256];
	JSONObject data = ApiResult(response, error, code, sizeof(code), message, sizeof(message));
	if (client == 0)
	{
		delete data;
		return;
	}
	if (data == null)
	{
		if (StrEqual(code, "link_code_invalid")) Chat(client, "%t", "Link code invalid");
		else if (StrEqual(code, "already_linked")) Chat(client, "%t", "Already linked");
		else ReportError(client, code, message);
		return;
	}
	// Claimed is not linked: the account owner still has to confirm it on the site.
	bool pending = data.HasKey("pending") && data.GetBool("pending");
	if (!pending && data.HasKey("linked") && data.GetBool("linked"))
	{
		char name[64];
		data.GetString("name", name, sizeof(name));
		Chat(client, "%t", "Link ok", name);
		Menu_Forget(client); // the site shows linked players a different menu
	}
	else
	{
		char text[256];
		if (data.HasKey("message") && !data.IsNull("message") && data.GetString("message", text, sizeof(text)) && text[0])
		{
			Chat(client, "%s", text);
		}
		else
		{
			Chat(client, "%t", "Link pending");
		}
	}
	delete data;
}

public Action Cmd_Balance(int client, int args)
{
	if (!Ready(client))
	{
		return Plugin_Handled;
	}
	char path[64];
	FormatEx(path, sizeof(path), "/players/steam:%s", g_SteamId[client]);
	Api("GET", path, null, OnPlayerCard, GetClientUserId(client));
	return Plugin_Handled;
}

public void OnPlayerCard(HTTPResponse response, int userid, const char[] error)
{
	int client = GetClientOfUserId(userid);
	char code[64], message[256];
	JSONObject data = ApiResult(response, error, code, sizeof(code), message, sizeof(message));
	if (client == 0)
	{
		delete data;
		return;
	}
	if (data == null)
	{
		ReportError(client, code, message);
		return;
	}
	if (!data.GetBool("linked"))
	{
		Chat(client, "%t", "Not linked");
	}
	else
	{
		char amount[32], currency[16];
		// RIPExt reads JSON reals and ints separately; 120.5 and 120 are both valid.
		if (data.HasKey("balance") && !data.IsNull("balance"))
		{
			float real = data.GetFloat("balance");
			if (real != 0.0)
			{
				FormatEx(amount, sizeof(amount), "%.2f", real);
			}
			else
			{
				IntToString(data.GetInt("balance"), amount, sizeof(amount));
			}
		}
		data.GetString("currency", currency, sizeof(currency));
		Chat(client, "%t", "Balance", amount, currency);
	}
	delete data;
}

public Action Cmd_Login(int client, int args)
{
	if (!Ready(client))
	{
		return Plugin_Handled;
	}
	JSONObject body = new JSONObject();
	JSONObject id = IdentityJson(g_SteamId[client]);
	body.Set("identity", id);
	delete id;
	Api("POST", "/accounts/login-url", body, OnLoginUrl, GetClientUserId(client));
	delete body;
	return Plugin_Handled;
}

public void OnLoginUrl(HTTPResponse response, int userid, const char[] error)
{
	int client = GetClientOfUserId(userid);
	char code[64], message[256];
	JSONObject data = ApiResult(response, error, code, sizeof(code), message, sizeof(message));
	if (client == 0)
	{
		delete data;
		return;
	}
	if (data == null)
	{
		ReportError(client, code, message);
		return;
	}
	char url[512];
	data.GetString("url", url, sizeof(url));
	delete data;
	ShowUrl(client, url);
	Chat(client, "%t", "Login hint");
}

// menu_enabled = false: behave as if the command did not exist (another plugin may own the same name).
public Action Cmd_Menu(int client, int args)
{
	if (!g_MenuEnabled)
	{
		return Plugin_Continue;
	}
	if (client == 0)
	{
		return Plugin_Handled;
	}
	Menu_Open(client, "root");
	return Plugin_Handled;
}

public Action Cmd_Settings(int client, int args)
{
	if (!g_MenuEnabled)
	{
		return Plugin_Continue;
	}
	if (client == 0)
	{
		return Plugin_Handled;
	}
	Menu_Open(client, "core.settings");
	return Plugin_Handled;
}
