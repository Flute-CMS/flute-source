// FluteSourceDemos — SourceTV demo recorder + chunked HTTP uploader for SourceMod games (CS:GO legacy, CS:S,
// TF2, DoD:S, HL2DM, ...). Port of the CS2 plugin Flute-CMS/cs2-demos: same init/chunk/complete steps and metadata
// schema, sent to the Flute site signed with the server's GameLink token.
#include <sourcemod>
#include <sdktools>
#include <SteamWorks>

#pragma semicolon 1
#pragma newdecls required
#pragma dynamic 1048576 // cells (4 MiB): the metadata JSON is read whole for the init request

#define DEMOS_VERSION "1.0.0"

public Plugin myinfo =
{
	name = "FluteSourceDemos",
	author = "FlamesONE",
	description = "SourceTV demo recorder + HTTP uploader",
	version = DEMOS_VERSION,
	url = "https://github.com/Flute-CMS/flute-source"
};

ConVar g_cvSite;
ConVar g_cvToken;
ConVar g_cvAllowHttp;
ConVar g_cvVoice;
ConVar g_cvPrivacy;

char g_Site[512];
char g_Key[65];                    // sha256(token): signs requests, checks answers
char g_KeyId[33];                  // X-Flute-Key
char g_Dir[PLATFORM_MAX_PATH];     // absolute-ish SM path: <game>/addons/sourcemod/data/demos
char g_GameDir[64];

// Optional: from the Flute link plugin (FluteSourceConnect); absent = no match_id in the metadata.
native bool FluteConnect_GetMatchId(char[] buffer, int maxlen);

#include "flute/pure.sp"
#include "flute/pure_guard.sp"
#include "demos/pure.sp"
#include "demos/meta.sp"
#include "demos/upload.sp"

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("FluteConnect_GetMatchId");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvSite = CreateConVar("demos_site", "", "Flute site root, e.g. https://example.com (uploads go to /api/v1/demos/upload). Empty = keep demos locally", FCVAR_PROTECTED);
	g_cvToken = CreateConVar("demos_token", "", "Server token from Admin → Servers → GameLink (flute_srv_...); never sent, it signs the requests", FCVAR_PROTECTED | FCVAR_DONTRECORD);
	g_cvAllowHttp = CreateConVar("demos_allow_http", "0", "Allow an http:// site URL (only for a site on this machine or a network you trust)", _, true, 0.0, true, 1.0);
	g_cvVoice = CreateConVar("demos_voice_capture", "1", "Make SourceTV hear every player so voice lands in the demo", _, true, 0.0, true, 1.0);
	g_cvPrivacy = CreateConVar("demos_voice_privacy_notice", "1", "Metadata flag: dashboards should tell players voice is recorded", _, true, 0.0, true, 1.0);
	AutoExecConfig(true, "flute_demos");

	GetGameFolderName(g_GameDir, sizeof(g_GameDir));
	BuildPath(Path_SM, g_Dir, sizeof(g_Dir), "data/demos");

	Meta_Init();
	Upload_Init();
	RegServerCmd("demos_status", Cmd_Status, "Print the demo upload queue state");
}

public void OnConfigsExecuted()
{
	LoadConfig();
	Meta_ApplySourceTVConfig();
	// Every map start re-scans the demo dir, so a backend outage heals on the next map without a reload.
	Upload_ScanPending();
}

void LoadConfig()
{
	char token[256], problem[128];
	g_cvSite.GetString(g_Site, sizeof(g_Site));
	g_cvToken.GetString(token, sizeof(token));
	TrimString(g_Site);
	TrimString(token);
	int len = strlen(g_Site);
	while (len > 0 && g_Site[len - 1] == '/')
	{
		g_Site[--len] = 0;
	}

	if (g_Site[0] == 0)
	{
		LogMessage("config: demos_site empty — uploads disabled, demos will be kept locally");
	}
	else if (SiteUrlProblem(g_Site, g_cvAllowHttp.BoolValue, "demos_allow_http", problem, sizeof(problem)))
	{
		LogError("config: demos_site: %s — uploads disabled", problem);
		g_Site[0] = 0;
	}
	else if (token[0] == 0)
	{
		LogError("config: demos_token empty — uploads disabled");
		g_Site[0] = 0;
	}
	Sha256Hex(token, g_Key);
	KeyId(token, g_KeyId);
}

bool EnsureDemoDir()
{
	char parent[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, parent, sizeof(parent), "data");
	if (!DirExists(parent))
	{
		CreateDirectory(parent, 511);
	}
	if (DirExists(g_Dir) || CreateDirectory(g_Dir, 509))
	{
		return true;
	}
	LogError("cannot create demo dir %s", g_Dir);
	return false;
}

public Action Cmd_Status(int args)
{
	Upload_PrintStatus();
	return Plugin_Handled;
}
