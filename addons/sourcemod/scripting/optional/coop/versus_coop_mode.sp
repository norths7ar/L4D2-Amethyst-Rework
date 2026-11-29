#pragma semicolon 1
#pragma newdecls required
#include <sourcemod>
#include <sdktools>
#include <dhooks>
#include <left4dhooks>
#include <sourcescramble>
#include <campaign_switcher>

#define PLUGIN_NAME						"Versus Coop Mode"
#define PLUGIN_AUTHOR					"sorallll, norths7ar"
#define PLUGIN_DESCRIPTION				""
#define PLUGIN_VERSION					"1.1.0"
#define PLUGIN_URL						""

#define GAMEDATA						"versus_coop_mode"

#define OFFSET_ISFIRSTROUNDFINISHED		"m_bIsFirstRoundFinished"
#define OFFSET_ISSECONDROUNDFINISHED	"m_bIsSecondRoundFinished"

#define PATCH_SWAPTEAMS_PATCH1			"SwapTeams::Patch1"
#define PATCH_SWAPTEAMS_PATCH2			"SwapTeams::Patch2"
#define PATCH_CLEANUPMAP_PATCH			"CleanUpMap::ShouldCreateEntity::Patch"

#define DETOUR_RESTARTVSMODE			"DD::CDirectorVersusMode::RestartVsMode"

bool
	g_bTransitionFired;

int
	m_bIsFirstRoundFinished,
	m_bIsSecondRoundFinished;

int g_mapOffset;
int g_startedOffset;
int g_exitRef = INVALID_ENT_REFERENCE;
bool g_terminalExit;
bool g_startContext;
bool g_changeContext;

public Plugin myinfo = {
	name = PLUGIN_NAME,
	author = PLUGIN_AUTHOR,
	description = PLUGIN_DESCRIPTION,
	version = PLUGIN_VERSION,
	url = PLUGIN_URL
};

public void OnPluginStart() {
	InitGameData();
	CreateConVar("versus_coop_mode_version", PLUGIN_VERSION, "Versus Coop Mode plugin version.", FCVAR_NOTIFY|FCVAR_DONTRECORD);
	HookUserMessage(GetUserMessageId("VGUIMenu"), umVGUIMenu, true);
	AddCommandListener(BlockChooseTeam, "chooseteam");
	HookEvent("round_start",	Event_RoundStart,		EventHookMode_PostNoCopy);
	HookEvent("map_transition", Event_MapTransition,	EventHookMode_Pre);
}

void InitGameData() {
	char buffer[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, buffer, sizeof buffer, "gamedata/%s.txt", GAMEDATA);
	if (!FileExists(buffer))
		SetFailState("\n==========\nMissing required file: \"%s\".\n==========", buffer);

	GameData hGameData = new GameData(GAMEDATA);
	if (!hGameData)
		SetFailState("Failed to load \"%s.txt\" gamedata.", GAMEDATA);

	GetOffsets(hGameData);
	InitPatchs(hGameData);
	SetupDetours(hGameData);

	delete hGameData;
}

void GetOffsets(GameData hGameData = null) {
	Offset(hGameData, OFFSET_ISFIRSTROUNDFINISHED, m_bIsFirstRoundFinished);
	Offset(hGameData, OFFSET_ISSECONDROUNDFINISHED, m_bIsSecondRoundFinished);
	Offset(hGameData, "InfoChangelevel::m_mapName", g_mapOffset);
	Offset(hGameData, "InfoChangelevel::m_bChangeLevelStarted", g_startedOffset);
}

void Offset(GameData hGameData = null, const char[] name, int &offset) {
	offset = hGameData.GetOffset(name);
	if (offset == -1)
		SetFailState("Failed to find offset: \"%s\"", name);
}

void InitPatchs(GameData hGameData = null) {
	MemoryPatch patch;
	Patch(hGameData, patch, PATCH_SWAPTEAMS_PATCH1);
	Patch(hGameData, patch, PATCH_SWAPTEAMS_PATCH2);
	Patch(hGameData, patch, PATCH_CLEANUPMAP_PATCH);
}

void Patch(GameData hGameData = null, MemoryPatch &patch, const char[] name) {
	patch = MemoryPatch.CreateFromConf(hGameData, name);
	if (!patch.Validate())
		SetFailState("Failed to verify patch: \"%s\"", name);
	else if (patch.Enable())
		PrintToServer("[%s] Enabled patch: \"%s\"", PLUGIN_NAME, name);
}

void SetupDetours(GameData hGameData = null) {
	DynamicDetour dDetour = DynamicDetour.FromConf(hGameData, DETOUR_RESTARTVSMODE);
	if (!dDetour)
		SetFailState("Failed to create DynamicDetour: \"%s\"", DETOUR_RESTARTVSMODE);

	if (!dDetour.Enable(Hook_Pre, DD_CDirectorVersusMode_RestartVsMode_Pre))
		SetFailState("Failed to detour pre: \"%s\"", DETOUR_RESTARTVSMODE);
		
	if (!dDetour.Enable(Hook_Post, DD_CDirectorVersusMode_RestartVsMode_Post))
		SetFailState("Failed to detour post: \"%s\"", DETOUR_RESTARTVSMODE);

	SetupTransitionDetour(hGameData, "InfoChangelevel::StartChangeLevel", StartChangeLevel_Pre, StartChangeLevel_Post);
	SetupTransitionDetour(hGameData, "InfoChangelevel::ChangeLevelNow", ChangeLevelNow_Pre, ChangeLevelNow_Post);
	SetupTransitionDetour(hGameData, "CDirectorVersusMode::SurvivorsCanLevelChange", SurvivorsCanLevelChange_Pre);
}

void SetupTransitionDetour(GameData data, const char[] name, DHookCallback pre, DHookCallback post = INVALID_FUNCTION) {
	DynamicDetour detour = DynamicDetour.FromConf(data, name);
	if (!detour || !detour.Enable(Hook_Pre, pre))
		SetFailState("Failed to detour %s", name);
	if (post != INVALID_FUNCTION && !detour.Enable(Hook_Post, post))
		SetFailState("Failed to post-detour %s", name);
}

MRESReturn StartChangeLevel_Pre(int entity, DHookParam params) {
	if (!L4D_IsVersusMode())
		return MRES_Ignored;
	if (g_exitRef != INVALID_ENT_REFERENCE)
		return MRES_Supercede;
	if (GetEntData(entity, g_startedOffset, 1))
		return MRES_Ignored;

	char target[32];
	GetEntDataString(entity, g_mapOffset, target, sizeof(target));
	bool valid = target[0] && IsMapValid(target);
	if (!valid && !L4D_IsMissionFinalMap()) {
		LogError("Checkpoint exit %d has unavailable target '%s' before the mission's last chapter", entity, target);
		return MRES_Supercede;
	}

	// Claim before map_transition: the VS round-end path can run during this call.
	g_exitRef = EntIndexToEntRef(entity);
	g_terminalExit = !valid;
	g_bTransitionFired = false;
	g_startContext = true;
	return MRES_Ignored;
}

MRESReturn StartChangeLevel_Post(int entity, DHookParam params) {
	if (!g_startContext)
		return MRES_Ignored;
	g_startContext = false;
	// Engine cvars/guards can reject the start without issuing map_transition.
	if (!g_bTransitionFired) {
		ResetTransition();
		return MRES_Ignored;
	}
	if (g_terminalExit && !CampaignSwitcher_CompleteCampaign())
		LogError("Checkpoint completed the campaign, but no next campaign could be scheduled");
	return MRES_Ignored;
}

MRESReturn ChangeLevelNow_Pre(int entity) {
	if (EntIndexToEntRef(entity) != g_exitRef)
		return MRES_Ignored;
	if (g_terminalExit)
		return MRES_Supercede;
	g_changeContext = true;
	return MRES_Ignored;
}

MRESReturn ChangeLevelNow_Post(int entity) {
	g_changeContext = false;
	return MRES_Ignored;
}

MRESReturn SurvivorsCanLevelChange_Pre(Address pThis, DHookReturn result) {
	if ((!g_startContext && !g_changeContext) || g_terminalExit)
		return MRES_Ignored;
	result.Value = true;
	return MRES_Supercede;
}

MRESReturn DD_CDirectorVersusMode_RestartVsMode_Pre(Address pThis, DHookReturn hReturn) {
	if (g_exitRef != INVALID_ENT_REFERENCE)
		return MRES_Supercede;
	StoreToAddress(L4D_GetPointer(POINTER_DIRECTOR) + view_as<Address>(m_bIsFirstRoundFinished), g_bTransitionFired ? 1 : 0, NumberType_Int8);
	return MRES_Ignored;
}

MRESReturn DD_CDirectorVersusMode_RestartVsMode_Post(Address pThis, DHookReturn hReturn) {
	if (g_exitRef != INVALID_ENT_REFERENCE)
		return MRES_Ignored;
	if (!g_bTransitionFired) {
		StoreToAddress(L4D_GetPointer(POINTER_DIRECTOR) + view_as<Address>(m_bIsFirstRoundFinished), 0, NumberType_Int8);
		StoreToAddress(L4D_GetPointer(POINTER_DIRECTOR) + view_as<Address>(m_bIsSecondRoundFinished), 0, NumberType_Int8);
	}

	g_bTransitionFired = false;
	return MRES_Ignored;
}

// Team assignment belongs to player_manager; the Versus team picker has no
// useful choices in Coop. Keep jointeam available for !join/!spec and restores.
Action BlockChooseTeam(int client, const char[] command, int argc) {
	return Plugin_Handled;
}

Action umVGUIMenu(UserMsg msg_id, BfRead msg, const int[] players, int playersNum, bool reliable, bool init) {
	static char buffer[26];
	msg.ReadString(buffer, sizeof buffer, true);
	if (strcmp(buffer, "fullscreen_vs_scoreboard") == 0)
		return Plugin_Handled;

	// "team" is the client viewport's PANEL_TEAM name. Block automatic opens
	// as well as the command above; still allow messages that close the panel.
	if (strcmp(buffer, "team") == 0 && msg.ReadByte() != 0)
		return Plugin_Handled;

	return Plugin_Continue;
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast) {
	ResetTransition();
}

public void OnMapEnd() {
	ResetTransition();
}

void ResetTransition() {
	g_bTransitionFired = false;
	g_exitRef = INVALID_ENT_REFERENCE;
	g_terminalExit = false;
	g_startContext = false;
	g_changeContext = false;
}

Action Event_MapTransition(Event event, const char[] name, bool dontBroadcast) {
	if (!L4D_IsVersusMode())
		return Plugin_Continue;

	if (!OnChangelevelStart()) {
		g_bTransitionFired = false;
		return Plugin_Handled;
	}

	g_bTransitionFired = true;
	return Plugin_Continue;
}

/* ZombieManager::OnChangelevelStart(ZombieManager *__hidden this) */
bool OnChangelevelStart() {
	return !LoadFromAddress(L4D_GetPointer(POINTER_ZOMBIEMANAGER) + view_as<Address>(4), NumberType_Int32);
}
