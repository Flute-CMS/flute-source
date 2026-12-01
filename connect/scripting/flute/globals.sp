// Every global and constant in one place: SourcePawn needs variables declared before first use.

// config.sp
ConVar g_cvUrl;
ConVar g_cvToken;
ConVar g_cvAllowHttp;
ConVar g_cvAllowAdminGroups;
ConVar g_cvAllowRaw;
ConVar g_cvTimeout;
ConVar g_cvEvents;
ConVar g_cvPrefix;
ConVar g_cvDebug;
KeyValues g_Kv;            // configs/flute_connect.cfg, never null after Config_Load
char g_Blacklist[1024];

// http.sp
#define FLUTE_API "/api/v1/link"
#define BODY_MAX 65536
char g_LastError[128];
int g_TsLastSec;
int g_TsLastMs;
int g_NonceSeq;
char g_AnswerNonce[33];   // nonce of the request whose callback is running
int g_ApiStatus;          // HTTP status of the last answer ApiResult read; 0 = no answer the plugin may trust

// state.sp
#define DONE_TTL 86400
#define ACKS_MAX 5000
JSONObject g_State;
char g_StatePath[PLATFORM_MAX_PATH];
JSONObject g_Done, g_Sanctions, g_Grants;
JSONArray g_Pending, g_Acks;

// sync.sp
#define SYNC_MIN 3.0
#define SYNC_JOIN 1.0     // early sync after a join: the site re-delivers require_online commands
#define DEFER_RETRY 60    // retry_in of a deferral the site cannot foresee (no require_online)
#define SYNC_MAX 120.0
#define BATCH_MAX 100
Handle g_SyncTimer;
bool g_SyncInFlight;
int g_ServerId;
int g_LastSyncOk;
int g_ClockSkew;            // site time − local time, seconds
float g_NextSyncIn;
float g_Backoff;
int g_SentAcks;
int g_SentEvents;
char g_MenuVersion[64];
char g_SteamId[MAXPLAYERS + 1][24];

// commands.sp
char g_OutcomeReason[64];

// actions.sp
#define MENU_LABEL_MAX 64   // bytes: 64 ASCII or ~32 Cyrillic characters
#define MENU_TITLE_CHARS 32 // reported to the site as max_title_len
bool g_Gagged[MAXPLAYERS + 1];

// events.sp
#define EVENTS_MAX 500
JSONArray g_Events;
char g_RunId[20];         // event ids are "<run>-<n>": unique on this server across restarts
int g_EventSeq;

// stats.sp
ConVar g_cvStats;
int g_Stats[MAXPLAYERS + 1][STAT_COUNT]; // deltas since the player's last player.stats
int g_StatsSpan;                          // never reused within a run: part of every player.stats id
bool g_FirstBloodPending;
int g_HitTick[MAXPLAYERS + 1];
int g_HitVictim[MAXPLAYERS + 1];

// sanctions.sp
StringMap g_Echo;

// menu.sp
JSONObject g_MenuRoot[MAXPLAYERS + 1];          // cached "root" page; null = fetch on open
ArrayList g_MenuStack[MAXPLAYERS + 1];          // ids of the pages the player walked through
char g_ConfirmItem[MAXPLAYERS + 1][96];
float g_MenuBusyUntil[MAXPLAYERS + 1];

// account.sp
float g_AccountBusyUntil[MAXPLAYERS + 1];

// match.sp
char g_MatchId[17];        // "" = no match: between maps, or before the first map start
char g_MatchMap[128];
char g_MatchStartedAt[24];
bool g_RoundOver;          // between round_end and the next round_start

// report.sp
ReportLog g_ReportLog;
ArrayList g_ChatLines[MAXPLAYERS + 1]; // ChatLine, oldest first; null until the player writes

// flute_connect.sp
bool g_MenuEnabled = true;  // sync.menu_enabled: the admin can switch the in-game menu off
bool g_Joined[MAXPLAYERS + 1];
