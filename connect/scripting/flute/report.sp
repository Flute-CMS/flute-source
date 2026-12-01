// !report (PROTOCOL.md §6.2 `chat.report`): pick a player, pick a reason. Chat lines are kept in memory per
// player and leave the server only inside a report about that player. Settings: configs/flute_connect.cfg → "report".

int Report_Int(const char[] key, int def)
{
	char value[16];
	IntToString(def, value, sizeof(value));
	Config_Get("report", key, value, sizeof(value), value);
	return StringToInt(value);
}

bool Report_Enabled()
{
	return Report_Int("enabled", 1) != 0;
}

public void OnClientSayCommand_Post(int client, const char[] command, const char[] sArgs)
{
	if (client <= 0 || IsFakeClient(client) || !sArgs[0] || sArgs[0] == '!' || sArgs[0] == '/')
	{
		return;
	}
	int keep = Report_Int("chat_lines", 10);
	keep = keep > 20 ? 20 : keep;
	if (keep <= 0)
	{
		return;
	}
	if (g_ChatLines[client] == null)
	{
		g_ChatLines[client] = new ArrayList(sizeof(ChatLine));
	}
	ChatLine line;
	line.at = GetTime();
	line.team = StrEqual(command, "say_team");
	strcopy(line.text, sizeof(line.text), sArgs);
	g_ChatLines[client].PushArray(line);
	while (g_ChatLines[client].Length > keep)
	{
		g_ChatLines[client].Erase(0);
	}
}

void Report_Forget(int client)
{
	delete g_ChatLines[client];
}

public Action Cmd_Report(int client, int args)
{
	if (!Report_Enabled())
	{
		return Plugin_Continue;
	}
	if (client == 0)
	{
		ReplyToCommand(client, "[Flute] in-game only");
		return Plugin_Handled;
	}
	if (!g_SteamId[client][0])
	{
		Chat(client, "%t", "No Steam ID");
		return Plugin_Handled;
	}
	if (args > 0)
	{
		char pattern[MAX_NAME_LENGTH];
		GetCmdArgString(pattern, sizeof(pattern));
		StripQuotes(pattern);
		TrimString(pattern);
		int target = FindTarget(client, pattern, true, false);
		if (target == client)
		{
			Chat(client, "%t", "Report self");
		}
		else if (target > 0)
		{
			ShowReasons(client, target);
		}
		return Plugin_Handled;
	}
	ShowTargets(client);
	return Plugin_Handled;
}

static void ShowTargets(int client)
{
	Menu menu = new Menu(MenuHandler_ReportTarget);
	menu.SetTitle("%T", "Report pick player", client);
	char userid[12], name[MAX_NAME_LENGTH];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i != client && IsClientInGame(i) && !IsFakeClient(i) && g_SteamId[i][0])
		{
			IntToString(GetClientUserId(i), userid, sizeof(userid));
			GetClientName(i, name, sizeof(name));
			menu.AddItem(userid, name);
		}
	}
	if (menu.ItemCount == 0)
	{
		delete menu;
		Chat(client, "%t", "Report nobody");
		return;
	}
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_ReportTarget(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	else if (action == MenuAction_Select)
	{
		char userid[12];
		menu.GetItem(param, userid, sizeof(userid));
		int target = GetClientOfUserId(StringToInt(userid));
		if (target > 0)
		{
			ShowReasons(client, target);
		}
		else
		{
			Chat(client, "%t", "Report gone");
		}
	}
	return 0;
}

static void ShowReasons(int client, int target)
{
	char list[512], codes[16][48], name[MAX_NAME_LENGTH], info[64], phrase[64], label[128];
	Config_Get("report", "reasons", list, sizeof(list), "wallhack,aimbot,abuse,grief,other");
	int count = ExplodeString(list, ",", codes, sizeof(codes), sizeof(codes[]));
	GetClientName(target, name, sizeof(name));
	Menu menu = new Menu(MenuHandler_ReportReason);
	menu.SetTitle("%T", "Report pick reason", client, name);
	for (int i = 0; i < count; i++)
	{
		TrimString(codes[i]);
		if (!codes[i][0])
		{
			continue;
		}
		// The code is what the site files the report under; a reason without a phrase shows the code itself.
		FormatEx(phrase, sizeof(phrase), "Reason %s", codes[i]);
		if (TranslationPhraseExists(phrase))
		{
			FormatEx(label, sizeof(label), "%T", phrase, client);
		}
		else
		{
			strcopy(label, sizeof(label), codes[i]);
		}
		FormatEx(info, sizeof(info), "%d %s", GetClientUserId(target), codes[i]);
		menu.AddItem(info, label);
	}
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_ReportReason(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	else if (action == MenuAction_Select)
	{
		char info[64], reason[48];
		menu.GetItem(param, info, sizeof(info));
		int split = SplitString(info, " ", reason, sizeof(reason));
		int target = GetClientOfUserId(StringToInt(reason));
		if (target > 0 && g_SteamId[target][0])
		{
			Report_Submit(client, target, info[split]);
		}
		else
		{
			Chat(client, "%t", "Report gone");
		}
	}
	return 0;
}

void Report_Submit(int client, int target, const char[] reason)
{
	int sameSeconds = Report_Int("same_target_seconds", 300);
	int windowSeconds = Report_Int("window_seconds", 600);
	int who = SteamToAccountId(g_SteamId[client]), whom = SteamToAccountId(g_SteamId[target]), now = GetTime();
	bool sameTarget;
	int wait = g_ReportLog.Wait(who, whom, now, sameSeconds, Report_Int("max_reports", 3), windowSeconds, sameTarget);
	if (wait > 0)
	{
		Chat(client, "%t", sameTarget ? "Report same" : "Report many", wait);
		return;
	}
	g_ReportLog.Add(who, whom, now, sameSeconds > windowSeconds ? sameSeconds : windowSeconds);

	char targetName[MAX_NAME_LENGTH], name[MAX_NAME_LENGTH], map[128];
	GetClientName(target, targetName, sizeof(targetName));
	GetClientName(client, name, sizeof(name));
	JSONObject data = new JSONObject();
	JSONObject identity = IdentityJson(g_SteamId[target]);
	data.Set("target", identity);
	delete identity;
	data.SetString("target_name", targetName);
	data.SetString("reason", reason);
	GetCurrentMap(map, sizeof(map));
	data.SetString("map", map);
	if (g_MatchId[0])
	{
		data.SetString("match_id", g_MatchId);
		int round = Match_Round();
		if (round >= 0)
		{
			data.SetInt("round", round);
		}
	}
	JSONObject stats = new JSONObject();
	stats.SetInt("kills", GetClientFrags(target));
	stats.SetInt("deaths", GetClientDeaths(target));
	data.Set("target_stats", stats);
	delete stats;
	JSONArray chat = RecentChat(target, now - Report_Int("chat_seconds", 300));
	data.Set("recent_chat", chat);
	delete chat;

	Events_Push("chat.report", g_SteamId[client], name, data);
	Sync_Soon();
	Chat(client, "%t", "Report sent", targetName);
}

static JSONArray RecentChat(int client, int since)
{
	JSONArray list = new JSONArray();
	if (g_ChatLines[client] == null)
	{
		return list;
	}
	ChatLine line;
	char at[24];
	for (int i = 0; i < g_ChatLines[client].Length; i++)
	{
		g_ChatLines[client].GetArray(i, line);
		if (line.at < since)
		{
			continue;
		}
		JSONObject item = new JSONObject();
		FormatIso8601(line.at, at, sizeof(at));
		item.SetString("at", at);
		item.SetString("text", line.text);
		item.SetBool("team", line.team);
		list.Push(item);
		delete item;
	}
	return list;
}
