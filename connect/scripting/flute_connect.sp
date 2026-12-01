// FluteSourceConnect — Flute CMS GameLink plugin for SourceMod games (CS:GO, CS:S, TF2, L4D2, …).
// Protocol: Flute GameLink v1 (PROTOCOL.md in the Flute core, app/Core/Api/GameLink/PROTOCOL.md).
#pragma semicolon 1
#pragma newdecls required
#pragma dynamic 65536 // cells: room for a 64 KB request body when signing

#include <sourcemod>
#include <sdktools>
#include <ripext>

#define FLUTE_VERSION "1.0.0"
#define FLUTE_PLUGIN "FluteSourceConnect/" ... FLUTE_VERSION

public Plugin myinfo =
{
	name = "FluteSourceConnect",
	author = "Flute CMS",
	description = "Links a SourceMod server to a Flute CMS site (GameLink API)",
	version = FLUTE_VERSION,
	url = "https://github.com/Flute-CMS/flute-source"
};

// Levels Ranks core (optional): the only integration called by native, it has no console command for exp.
native bool LR_ChangeClientValue(int client, int value);

#include "flute/pure.sp"
#include "flute/pure_stats.sp"
#include "flute/pure_report.sp"
#include "flute/pure_guard.sp"
#include "flute/globals.sp"
#include "flute/config.sp"
#include "flute/http.sp"
#include "flute/state.sp"
#include "flute/sync.sp"
#include "flute/actions.sp"
#include "flute/commands.sp"
#include "flute/events.sp"
#include "flute/stats.sp"
#include "flute/sanctions.sp"
#include "flute/menu.sp"
#include "flute/account.sp"
#include "flute/match.sp"
#include "flute/report.sp"

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
	MarkNativeAsOptional("LR_ChangeClientValue");
	CreateNative("FluteConnect_GetMatchId", Native_GetMatchId);
	RegPluginLibrary("flute_connect");
	return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("common.phrases");
	LoadTranslations("flute_connect.phrases");
	Config_Init();
	State_Load();
	Events_Init();
	Stats_Init();
	Match_Init();
	g_Echo = new StringMap();
	Account_Init();

	RegAdminCmd("sm_flute_setup", Cmd_Setup, ADMFLAG_ROOT, "sm_flute_setup <site url> <server token>");
	RegAdminCmd("sm_flute_status", Cmd_Status, ADMFLAG_ROOT, "Flute GameLink status");
	RegAdminCmd("sm_flute_sync", Cmd_SyncNow, ADMFLAG_ROOT, "Sync with the Flute site now");
	RegAdminCmd("sm_flute_reload", Cmd_Reload, ADMFLAG_ROOT, "Reload configs/flute_connect.cfg");

	CreateTimer(1.0, Timer_Tick, _, TIMER_REPEAT);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsClientAuthorized(i))
		{
			OnClientPostAdminCheck(i);
		}
	}
}

public void OnConfigsExecuted()
{
	Config_Load();
	if (!g_MatchId[0])
	{
		Match_Start(); // loaded mid-map
	}
	Sync_Schedule(1.0);
}

public void OnClientPostAdminCheck(int client)
{
	if (IsFakeClient(client) || !CacheSteamId(client))
	{
		return;
	}
	ApplyGrants(client);
	// Also fires again after every admin-cache rebuild (sm_reloadadmins): grants re-applied, the rest only once.
	if (!g_Joined[client])
	{
		g_Joined[client] = true;
		Events_PlayerJoin(client);
		Sync_Soon(SYNC_JOIN); // the site sees the player and re-delivers their require_online commands
		CreateTimer(3.0, Timer_Joined, GetClientUserId(client));
	}
}

public void OnClientDisconnect(int client)
{
	Stats_Flush(client);
	Events_PlayerQuit(client);
	Menu_Forget(client);
	Report_Forget(client);
	g_SteamId[client][0] = 0;
	g_Joined[client] = false;
	g_Gagged[client] = false;
}

public Action Timer_Tick(Handle timer)
{
	// Watchdog: an error inside a callback must never stop the sync loop for good.
	if (!g_SyncInFlight && g_SyncTimer == null)
	{
		Sync_Schedule(SYNC_MIN);
	}
	Commands_ProcessPending();
	Actions_ExpireSanctions();
	return Plugin_Continue;
}

// A few seconds after joining the player is in game: enforce local blocks.
public Action Timer_Joined(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client))
	{
		EnforceSanctions(client);
	}
	return Plugin_Stop;
}

public Action Cmd_Status(int client, int args)
{
	ReplyToCommand(client, "[Flute] %s | configured=%s server_id=%d last_sync=%ds ago next=%.0fs pending=%d acks=%d events=%d last_error=%s",
		FLUTE_PLUGIN,
		Config_IsReady() ? "yes" : "no",
		g_ServerId,
		g_LastSyncOk > 0 ? GetTime() - g_LastSyncOk : -1,
		g_NextSyncIn,
		State_Pending().Length,
		State_Acks().Length,
		g_Events.Length,
		g_LastError[0] ? g_LastError : "-");
	return Plugin_Handled;
}

public Action Cmd_SyncNow(int client, int args)
{
	Sync_Schedule(0.1);
	ReplyToCommand(client, "[Flute] sync scheduled");
	return Plugin_Handled;
}

public Action Cmd_Reload(int client, int args)
{
	Config_Load();
	ReplyToCommand(client, "[Flute] configs/flute_connect.cfg reloaded (command names change after a restart)");
	return Plugin_Handled;
}
