// In-game menu (PROTOCOL.md §8) rendered with SourceMod's Menu API: numbered lines, SourceMod paginates (7 per
// page + Back/Next/Exit, 6 on CS:GO). No images/HTML/descriptions are declared, so the site sends plain lines and
// label_short. A row is the label plus its right part: page " »", price or toggle " [..]", disabled " (reason)".


void Menu_Forget(int client)
{
	delete g_MenuRoot[client];
}

void Menu_DropAll()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		Menu_Forget(i);
	}
}

// Opens the menu at a page id ("root" or e.g. "core.settings").
void Menu_Open(int client, const char[] pageId)
{
	if (!g_SteamId[client][0])
	{
		Chat(client, "%t", "No Steam ID");
		return;
	}
	if (g_MenuStack[client] == null)
	{
		g_MenuStack[client] = new ArrayList(ByteCountToCells(96));
	}
	g_MenuStack[client].Clear();
	g_MenuStack[client].PushString("root");
	if (!StrEqual(pageId, "root"))
	{
		g_MenuStack[client].PushString(pageId);
	}
	if (g_MenuRoot[client] != null)
	{
		Menu_ShowTop(client);
		return;
	}
	Menu_Fetch(client);
}

void Menu_Fetch(int client)
{
	if (!Config_IsReady())
	{
		Chat(client, "%t", "Not configured");
		return;
	}
	char identity[48], lang[8], path[160];
	IdentityQuery(g_SteamId[client], identity, sizeof(identity));
	GetLanguageInfo(GetClientLanguage(client), lang, sizeof(lang));
	if (StrEqual(lang, "ua"))
	{
		strcopy(lang, sizeof(lang), "uk"); // SourceMod's code for Ukrainian; the site uses ISO 639-1
	}
	FormatEx(path, sizeof(path), "/menu?identity=%s&locale=%s", identity, lang);
	Api("GET", path, null, OnMenuFetched, GetClientUserId(client));
}

public void OnMenuFetched(HTTPResponse response, int userid, const char[] error)
{
	int client = GetClientOfUserId(userid);
	char code[64];
	JSONObject data = ApiResult(response, error, code, sizeof(code));
	if (client == 0)
	{
		delete data;
		return;
	}
	if (data == null)
	{
		ReportError(client, code, "");
		return;
	}
	delete g_MenuRoot[client];
	if (data.HasKey("enabled") && !data.GetBool("enabled"))
	{
		g_MenuEnabled = false;
	}
	else if (data.HasKey("root") && !data.IsNull("root"))
	{
		g_MenuRoot[client] = view_as<JSONObject>(data.Get("root"));
	}
	delete data;
	if (g_MenuRoot[client] == null)
	{
		Chat(client, "%t", g_MenuEnabled ? "Menu empty" : "Menu disabled");
		return;
	}
	Menu_ShowTop(client);
}

// Depth-first search among the descendants of node. Returns a new handle or null.
JSONObject FindChild(JSONObject node, const char[] id)
{
	if (!node.HasKey("items") || node.IsNull("items"))
	{
		return null;
	}
	JSONArray items = view_as<JSONArray>(node.Get("items"));
	JSONObject found = null;
	char childId[96];
	for (int i = 0; i < items.Length && found == null; i++)
	{
		JSONObject child = view_as<JSONObject>(items.Get(i));
		child.GetString("id", childId, sizeof(childId));
		if (StrEqual(childId, id))
		{
			found = child;
			continue;
		}
		found = FindChild(child, id);
		delete child;
	}
	delete items;
	return found;
}

// The root itself or a descendant, as a new handle (the root is re-read through JSONObject.Get on a wrapper).
JSONObject FindItem(int client, const char[] id)
{
	char rootId[96];
	g_MenuRoot[client].GetString("id", rootId, sizeof(rootId));
	if (StrEqual(id, rootId) || StrEqual(id, "root"))
	{
		JSONObject wrap = new JSONObject();
		wrap.Set("r", g_MenuRoot[client]);
		JSONObject root = view_as<JSONObject>(wrap.Get("r"));
		delete wrap;
		return root;
	}
	return FindChild(g_MenuRoot[client], id);
}

void Menu_ShowTop(int client)
{
	if (g_MenuRoot[client] == null || g_MenuStack[client] == null || g_MenuStack[client].Length == 0)
	{
		return;
	}
	char pageId[96];
	g_MenuStack[client].GetString(g_MenuStack[client].Length - 1, pageId, sizeof(pageId));
	JSONObject page = FindItem(client, pageId);
	if (page == null)
	{
		// The page vanished after a refresh: fall back to the root.
		g_MenuStack[client].Clear();
		g_MenuStack[client].PushString("root");
		page = FindItem(client, "root");
	}

	Menu menu = new Menu(MenuHandler_Page);
	char title[128], reasons[192];
	ShortLabel(page, title, sizeof(title));

	JSONArray items = (page.HasKey("items") && !page.IsNull("items")) ? view_as<JSONArray>(page.Get("items")) : new JSONArray();
	char id[96], type[16], line[192];
	for (int i = 0; i < items.Length; i++)
	{
		JSONObject item = view_as<JSONObject>(items.Get(i));
		item.GetString("id", id, sizeof(id));
		item.GetString("type", type, sizeof(type));
		if (StrEqual(type, "info"))
		{
			AddInfo(menu, item);
		}
		else
		{
			int draw = ItemLine(client, item, type, line, sizeof(line), reasons, sizeof(reasons));
			menu.AddItem(id, line, draw);
		}
		delete item;
	}
	if (menu.ItemCount == 0)
	{
		FormatEx(line, sizeof(line), "%T", "Menu empty", client);
		menu.AddItem("", line, ITEMDRAW_DISABLED);
	}
	delete items;
	delete page;
	if (reasons[0])
	{
		menu.SetTitle("%s\n%s", title[0] ? title : "Flute", reasons);
	}
	else
	{
		menu.SetTitle("%s", title[0] ? title : "Flute");
	}

	menu.ExitBackButton = g_MenuStack[client].Length > 1;
	menu.Display(client, MENU_TIME_FOREVER);
}

// label_short without the " [price]" the site appended to it (ItemLine puts it back), falling back to label.
void ShortLabel(JSONObject item, char[] out, int maxlen)
{
	out[0] = 0;
	if (item.HasKey("label_short") && !item.IsNull("label_short"))
	{
		item.GetString("label_short", out, maxlen);
		char price[64], suffix[72];
		if (PriceLabel(item, price, sizeof(price)))
		{
			FormatEx(suffix, sizeof(suffix), " [%s]", price);
			StripSuffix(out, suffix);
		}
	}
	if (!out[0] && item.HasKey("label") && !item.IsNull("label"))
	{
		item.GetString("label", out, maxlen);
	}
	Truncate(out, MENU_LABEL_MAX);
}

bool PriceLabel(JSONObject item, char[] out, int maxlen)
{
	out[0] = 0;
	return item.HasKey("price_label") && !item.IsNull("price_label") && item.GetString("price_label", out, maxlen) && out[0];
}

// Text of a selectable line; returns the draw style. A disabled item is drawn grey with no tail, its reason goes
// to the line under the title.
int ItemLine(int client, JSONObject item, const char[] type, char[] line, int maxlen, char[] reasons, int reasonsLen)
{
	char label[128], text[64], reason[64];
	ShortLabel(item, label, sizeof(label));
	MenuSide side = MenuSide_None;
	if (StrEqual(type, "page"))
	{
		side = MenuSide_Page;
	}
	else if (StrEqual(type, "toggle"))
	{
		FormatEx(text, sizeof(text), "%T", item.GetBool("value") ? "Toggle on" : "Toggle off", client);
		side = MenuSide_State;
	}
	else if (PriceLabel(item, text, sizeof(text)))
	{
		side = MenuSide_State;
	}
	bool disabled = item.HasKey("disabled") && item.GetBool("disabled");
	if (disabled)
	{
		side = MenuSide_None;
		if (item.HasKey("reason") && !item.IsNull("reason") && item.GetString("reason", reason, sizeof(reason)))
		{
			AddReason(reasons, reasonsLen, reason);
		}
	}
	MenuRow(label, side, text, line, maxlen);
	return disabled ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT;
}

// info lines are never cut (PROTOCOL.md §8.2): long text becomes several non-selectable lines, split at spaces.
void AddInfo(Menu menu, JSONObject item)
{
	char text[512];
	item.GetString("label", text, sizeof(text));
	int len = strlen(text), start = 0;
	while (start < len)
	{
		int end = start + MENU_LABEL_MAX;
		if (end >= len)
		{
			end = len;
		}
		else
		{
			int space = end;
			while (space > start && text[space] != ' ')
			{
				space--;
			}
			if (space > start)
			{
				end = space;
			}
			while (end > start && (text[end] & 0xC0) == 0x80)
			{
				end--; // never split a UTF-8 character
			}
		}
		char chunk[MENU_LABEL_MAX + 1];
		strcopy(chunk, end - start + 1 < sizeof(chunk) ? end - start + 1 : sizeof(chunk), text[start]);
		menu.AddItem("", chunk, ITEMDRAW_DISABLED);
		start = end;
		while (text[start] == ' ')
		{
			start++;
		}
	}
}

// Cuts at a UTF-8 character boundary.
void Truncate(char[] s, int max)
{
	if (strlen(s) <= max)
	{
		return;
	}
	int cut = max - 1;
	while (cut > 0 && (s[cut] & 0xC0) == 0x80)
	{
		cut--;
	}
	s[cut] = 0;
	StrCat(s, max + 3, "…");
}

public int MenuHandler_Page(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	else if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
	{
		if (g_MenuStack[client] != null && g_MenuStack[client].Length > 1)
		{
			g_MenuStack[client].Erase(g_MenuStack[client].Length - 1);
		}
		Menu_ShowTop(client);
	}
	else if (action == MenuAction_Select)
	{
		char id[96];
		menu.GetItem(param, id, sizeof(id));
		if (g_MenuRoot[client] == null)
		{
			return 0;
		}
		JSONObject item = FindItem(client, id);
		if (item == null)
		{
			return 0;
		}
		char type[16];
		item.GetString("type", type, sizeof(type));
		if (StrEqual(type, "page"))
		{
			g_MenuStack[client].PushString(id);
			Menu_ShowTop(client);
		}
		else if (StrEqual(type, "toggle"))
		{
			JSONObject payload = new JSONObject();
			payload.SetBool("value", !item.GetBool("value"));
			Menu_PostAction(client, id, payload);
		}
		else if (StrEqual(type, "button"))
		{
			Menu_PostAction(client, id, new JSONObject());
		}
		delete item;
	}
	return 0;
}

// payload is consumed.
void Menu_PostAction(int client, const char[] itemId, JSONObject payload)
{
	if (GetGameTime() < g_MenuBusyUntil[client])
	{
		delete payload;
		Chat(client, "%t", "Cooldown");
		return;
	}
	g_MenuBusyUntil[client] = GetGameTime() + 1.0;

	JSONObject body = new JSONObject();
	JSONObject id = IdentityJson(g_SteamId[client]);
	body.Set("identity", id);
	delete id;
	body.SetString("item_id", itemId);
	// Fresh per click: the site replays the first result for a repeated request_id instead of charging twice.
	char requestId[40];
	FormatEx(requestId, sizeof(requestId), "%08x%08x%08x%08x", GetURandomInt(), GetURandomInt(), GetURandomInt(), GetURandomInt());
	payload.SetString("request_id", requestId);
	body.Set("payload", payload);
	delete payload;
	strcopy(g_ConfirmItem[client], sizeof(g_ConfirmItem[]), itemId);
	Api("POST", "/menu/action", body, OnMenuAction, GetClientUserId(client));
	delete body;
}

public void OnMenuAction(HTTPResponse response, int userid, const char[] error)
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
		if (StrEqual(code, "unknown_menu_item"))
		{
			Menu_Forget(client);
			Menu_Fetch(client);
		}
		ReportError(client, code, message);
		return;
	}

	char result[16], text[256];
	data.GetString("result", result, sizeof(result));
	if (data.HasKey("message") && !data.IsNull("message") && data.GetString("message", text, sizeof(text)) && text[0])
	{
		Chat(client, "%s", text);
	}
	if (data.HasKey("notify") && !data.IsNull("notify"))
	{
		JSONObject notify = view_as<JSONObject>(data.Get("notify"));
		char title[96];
		notify.GetString("title", title, sizeof(title));
		notify.GetString("text", text, sizeof(text));
		Chat(client, "{green}%s{default} %s", title, text);
		delete notify;
	}
	if (data.HasKey("open_url") && !data.IsNull("open_url"))
	{
		JSONObject open = view_as<JSONObject>(data.Get("open_url"));
		open.GetString("url", text, sizeof(text));
		ShowUrl(client, text);
		delete open;
	}

	if (StrEqual(result, "confirm") && data.HasKey("confirm") && !data.IsNull("confirm"))
	{
		JSONObject confirm = view_as<JSONObject>(data.Get("confirm"));
		confirm.GetString("text", text, sizeof(text));
		delete confirm;
		ShowConfirm(client, text);
	}
	else
	{
		if (data.HasKey("refresh") && data.GetBool("refresh"))
		{
			Menu_Forget(client);
			Menu_Fetch(client);
		}
		else if (!StrEqual(result, "ok") || !data.HasKey("open_url") || data.IsNull("open_url"))
		{
			Menu_ShowTop(client);
		}
		if (StrEqual(result, "ok"))
		{
			Sync_Soon(); // deliveries created by the action arrive with the next sync
		}
	}
	delete data;
}

void ShowConfirm(int client, const char[] text)
{
	Menu menu = new Menu(MenuHandler_Confirm);
	menu.SetTitle("%s", text);
	char line[32];
	FormatEx(line, sizeof(line), "%T", "Confirm yes", client);
	menu.AddItem("yes", line);
	FormatEx(line, sizeof(line), "%T", "Confirm no", client);
	menu.AddItem("no", line);
	menu.ExitButton = false;
	menu.Display(client, 30);
}

public int MenuHandler_Confirm(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	else if (action == MenuAction_Select)
	{
		char choice[8];
		menu.GetItem(param, choice, sizeof(choice));
		if (StrEqual(choice, "yes"))
		{
			JSONObject payload = new JSONObject();
			payload.SetBool("confirmed", true);
			g_MenuBusyUntil[client] = 0.0;
			Menu_PostAction(client, g_ConfirmItem[client], payload);
		}
		else
		{
			Menu_ShowTop(client);
		}
	}
	return 0;
}

// Source chat links are not clickable: print to chat and console so it can be copied.
void ShowUrl(int client, const char[] url)
{
	Chat(client, "%t", "Open link", url);
	PrintToConsole(client, "[Flute] %s", url);
}

// Player-facing text for an API error code.
void ReportError(int client, const char[] code, const char[] message)
{
	if (StrEqual(code, "not_linked")) Chat(client, "%t", "Not linked");
	else if (StrEqual(code, "too_many_requests")) Chat(client, "%t", "Cooldown");
	else if (StrEqual(code, "insufficient_funds")) Chat(client, "%t", "Insufficient funds");
	else if (StrEqual(code, "network_error") || StrContains(code, "http_5") == 0 || StrEqual(code, "server_error")) Chat(client, "%t", "Site unreachable");
	else if (StrEqual(code, "feature_disabled")) { g_MenuEnabled = false; Chat(client, "%t", "Menu disabled"); }
	else if (StrEqual(code, "menu_item_disabled")) Chat(client, "%s", message[0] ? message : "—");
	else if (StrEqual(code, "unauthorized") || StrEqual(code, "invalid_signature")) Chat(client, "%t", "Not configured");
	else if (message[0]) Chat(client, "%s", message);
	else Chat(client, "%t", "Request failed", code);
}
