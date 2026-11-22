#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <left4dhooks>
#include <builtinvotes>
#include <vote_policy>
#include <map_rules>
#include <map_rules_api>

public Plugin myinfo =
{
	name = "Map settings",
	author = "Norths7ar",
	description = "Persistent map settings with administrator controls and survivor votes",
	version = "1.0.0"
};

Handle g_vote;
char g_voteKey[16], g_voteMap[64];
bool g_voteValue, g_voteOriginal;
int g_roundSerial, g_voteRound;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
	MapRules_MarkAPIsOptional();
	MarkNativeAsOptional("BlockTrolls_CanVote");
	return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("map_settings.phrases");
	MapRules_Init();
	RegConsoleCmd("sm_mset", CommandMapMenu, "本图地图规则设置。");
	HookEvent("round_start", SettingsRoundStart, EventHookMode_PostNoCopy);
}

public void OnRoundIsLive() { MapRules_Lock(); }
public void SettingsRoundStart(Event event, const char[] name, bool dontBroadcast) { g_roundSerial++; }
public void OnMapEnd()
{
	g_roundSerial++;
	if (g_vote != null && IsBuiltinVoteInProgress()) CancelBuiltinVote();
}

// Feature plugins own validation, active state and persistence.
static char g_mapMenuMap[MAXPLAYERS + 1][64];

bool MapMenu_Native(const char[] name)
{
	return GetFeatureStatus(FeatureType_Native, name) == FeatureStatus_Available;
}

Action CommandMapMenu(int client, int args)
{
	if (client == 0) ReplyToCommand(client, "%t", "MapMenuInGame");
	else ShowMapMenu(client);
	return Plugin_Handled;
}

void MapMenu_AddToggle(Menu menu, int client, const char[] key, const char[] label, bool active, bool saved, bool intro = false)
{
	char text[256], title[96], now[48], next[48];
	FormatEx(title, sizeof(title), "%T", label, client);
	FormatEx(now, sizeof(now), "%T", intro ? (active ? "MapMenuAlwaysSkip" : "MapMenuSkipCount") : (active ? "MapMenuAllowed" : "MapMenuBlocked"), client);
	FormatEx(next, sizeof(next), "%T", intro ? (saved ? "MapMenuAlwaysSkip" : "MapMenuSkipCount") : (saved ? "MapMenuAllowed" : "MapMenuBlocked"), client);
	if (active != saved) FormatEx(text, sizeof(text), "%T", "MapMenuPending", client, title, now, next);
	else FormatEx(text, sizeof(text), "%T", "MapMenuCurrent", client, title, now);
	menu.AddItem(key, text);
}

void MapMenu_AddDisabled(Menu menu, int client, const char[] phrase)
{
	char text[256];
	FormatEx(text, sizeof(text), "%T", phrase, client);
	menu.AddItem("", text, ITEMDRAW_DISABLED);
}

void ShowMapMenu(int client)
{
	if (!IsClientInGame(client)) return;
	if (!MapRules_Enabled())
	{
		PrintToChat(client, "%t", "MapMenuDisabled");
		return;
	}
	MapRules_CurrentMap(g_mapMenuMap[client], sizeof(g_mapMenuMap[]));
	Menu menu = new Menu(MapMenu_Handler);
	menu.SetTitle("%T", "MapMenuTitle", client, g_mapMenuMap[client]);
	if (MapMenu_Native("BossRules_GetStatic") && MapMenu_Native("BossRules_SetStatic"))
	{
		MapMenu_AddToggle(menu, client, "tank", "MapMenuTank", !BossRules_GetStatic(false), !BossRules_GetStatic(false, true));
		MapMenu_AddToggle(menu, client, "witch", "MapMenuWitch", !BossRules_GetStatic(true), !BossRules_GetStatic(true, true));
	}
	else MapMenu_AddDisabled(menu, client, "MapMenuBossMissing");
	if (MapMenu_Native("FinaleRules_CanEdit") && MapMenu_Native("FinaleRules_GetRound") && MapMenu_Native("FinaleRules_SetRound") && FinaleRules_CanEdit())
	{
		MapMenu_AddToggle(menu, client, "round1", "MapMenuWave1", FinaleRules_GetRound(0), FinaleRules_GetRound(0, true));
		MapMenu_AddToggle(menu, client, "round2", "MapMenuWave2", FinaleRules_GetRound(1), FinaleRules_GetRound(1, true));
		MapMenu_AddToggle(menu, client, "round3", "MapMenuWave3", FinaleRules_GetRound(2), FinaleRules_GetRound(2, true));
	}
	else if (L4D_IsMissionFinalMap()) MapMenu_AddDisabled(menu, client, "MapMenuFinaleUnavailable");
	if (MapMenu_Native("SkipIntro_IsOfficialForced") && MapMenu_Native("SkipIntro_GetAlways") && MapMenu_Native("SkipIntro_SetAlways"))
	{
		if (SkipIntro_IsOfficialForced()) MapMenu_AddDisabled(menu, client, "MapMenuOfficialIntro");
		else MapMenu_AddToggle(menu, client, "intro", "MapMenuIntro", SkipIntro_GetAlways(), SkipIntro_GetAlways(true), true);
	}
	else MapMenu_AddDisabled(menu, client, "MapMenuIntroMissing");
	if (MapMenu_Native("EntityRules_GetExplosives") && MapMenu_Native("EntityRules_SetExplosives"))
		MapMenu_AddToggle(menu, client, "explosives", "MapMenuExplosives", EntityRules_GetExplosives(), EntityRules_GetExplosives(true));
	else MapMenu_AddDisabled(menu, client, "MapMenuEntitiesMissing");
	if (MapMenu_Native("ResourceRules_GetGrenade") && MapMenu_Native("ResourceRules_SetGrenade"))
		MapMenu_AddToggle(menu, client, "grenade", "MapMenuGrenade", ResourceRules_GetGrenade(), ResourceRules_GetGrenade(true));
	else MapMenu_AddDisabled(menu, client, "MapMenuResourcesMissing");
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MapMenu_Handler(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) delete menu;
	else if (action == MenuAction_Select)
	{
		if (!IsClientInGame(client) || !MapRules_Enabled()) return 0;
		char map[64], key[16];
		MapRules_CurrentMap(map, sizeof(map));
		if (!StrEqual(map, g_mapMenuMap[client])) return 0;
		menu.GetItem(item, key, sizeof(key));
		bool value;
		if (GetSetting(key, true, value)) RequestSetting(client, key, !value);
		ShowMapMenu(client);
	}
	return 0;
}

bool GetSetting(const char[] key, bool saved, bool &value)
{
	if ((StrEqual(key, "tank") || StrEqual(key, "witch")) && MapMenu_Native("BossRules_GetStatic") && MapMenu_Native("BossRules_SetStatic"))
		value = !BossRules_GetStatic(StrEqual(key, "witch"), saved);
	else if (StrContains(key, "round") == 0 && MapMenu_Native("FinaleRules_CanEdit") && MapMenu_Native("FinaleRules_GetRound") && MapMenu_Native("FinaleRules_SetRound") && FinaleRules_CanEdit())
	{
		int slot = StringToInt(key[5]) - 1;
		if (slot < 0 || slot > 2) return false;
		value = FinaleRules_GetRound(slot, saved);
	}
	else if (StrEqual(key, "intro") && MapMenu_Native("SkipIntro_IsOfficialForced") && MapMenu_Native("SkipIntro_GetAlways") && MapMenu_Native("SkipIntro_SetAlways") && !SkipIntro_IsOfficialForced())
		value = SkipIntro_GetAlways(saved);
	else if (StrEqual(key, "explosives") && MapMenu_Native("EntityRules_GetExplosives") && MapMenu_Native("EntityRules_SetExplosives"))
		value = EntityRules_GetExplosives(saved);
	else if (StrEqual(key, "grenade") && MapMenu_Native("ResourceRules_GetGrenade") && MapMenu_Native("ResourceRules_SetGrenade"))
		value = ResourceRules_GetGrenade(saved);
	else return false;
	return true;
}

void SettingText(const char[] key, bool value, int client, char[] label, int labelLength, char[] state, int stateLength)
{
	char phrase[40];
	if (StrEqual(key, "tank")) strcopy(phrase, sizeof(phrase), "MapMenuTank");
	else if (StrEqual(key, "witch")) strcopy(phrase, sizeof(phrase), "MapMenuWitch");
	else if (StrContains(key, "round") == 0) FormatEx(phrase, sizeof(phrase), "MapMenuWave%s", key[5]);
	else if (StrEqual(key, "intro")) strcopy(phrase, sizeof(phrase), "MapMenuIntro");
	else if (StrEqual(key, "explosives")) strcopy(phrase, sizeof(phrase), "MapMenuExplosives");
	else strcopy(phrase, sizeof(phrase), "MapMenuGrenade");
	FormatEx(label, labelLength, "%T", phrase, client);
	FormatEx(state, stateLength, "%T", StrEqual(key, "intro") ? (value ? "MapMenuAlwaysSkip" : "MapMenuSkipCount") : (value ? "MapMenuAllowed" : "MapMenuBlocked"), client);
}

bool ApplySetting(const char[] key, bool value)
{
	bool current, saved;
	if (!MapRules_Enabled() || !GetSetting(key, true, current)) return false;
	if (StrEqual(key, "tank") || StrEqual(key, "witch")) saved = BossRules_SetStatic(StrEqual(key, "witch"), !value);
	else if (StrContains(key, "round") == 0) saved = FinaleRules_SetRound(StringToInt(key[5]) - 1, value);
	else if (StrEqual(key, "intro")) saved = SkipIntro_SetAlways(value);
	else if (StrEqual(key, "explosives")) saved = EntityRules_SetExplosives(value);
	else if (StrEqual(key, "grenade")) saved = ResourceRules_SetGrenade(value);
	if (!saved) return false;
	GetSetting(key, false, current);
	for (int client = 1; client <= MaxClients; client++)
	{
		if (!IsClientInGame(client) || IsFakeClient(client)) continue;
		char label[96], state[48];
		SettingText(key, value, client, label, sizeof(label), state, sizeof(state));
		PrintToChat(client, "%t", current == value ? "MapMenuSavedNow" : "MapMenuSavedNext", label, state);
	}
	return true;
}

bool IsHumanSurvivor(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client) && GetClientTeam(client) == 2;
}

void RequestSetting(int client, const char[] key, bool value)
{
	// sm_mset is public; a separate access name preserves the b-flag direct path.
	bool admin = CheckCommandAccess(client, "sm_mset_direct", ADMFLAG_GENERIC, true);
	if (!admin && !IsHumanSurvivor(client))
	{
		PrintToChat(client, "%t", "MapMenuSurvivorsOnly");
		return;
	}
	int players[MAXPLAYERS], count;
	for (int i = 1; i <= MaxClients; i++) if (IsHumanSurvivor(i)) players[count++] = i;
	if (admin || count == 1)
	{
		if (!ApplySetting(key, value)) PrintToChat(client, "%t", "MapMenuSaveFailed");
		return;
	}
	if (!VotePolicy_CheckCaller(client)) return;
	if (!IsNewBuiltinVoteAllowed())
	{
		PrintToChat(client, "%t", "MapMenuVoteBusy");
		return;
	}
	g_vote = CreateBuiltinVote(SettingsVoteHandler, BuiltinVoteType_Custom_YesNo, BuiltinVoteAction_Cancel | BuiltinVoteAction_End);
	if (g_vote == null) return;
	strcopy(g_voteKey, sizeof(g_voteKey), key);
	MapRules_CurrentMap(g_voteMap, sizeof(g_voteMap));
	g_voteRound = g_roundSerial;
	g_voteValue = value;
	GetSetting(key, true, g_voteOriginal);
	char label[96], state[48], question[256];
	SettingText(key, value, client, label, sizeof(label), state, sizeof(state));
	FormatEx(question, sizeof(question), "%T", "MapMenuVote", client, label, state);
	SetBuiltinVoteArgument(g_vote, question);
	SetBuiltinVoteInitiator(g_vote, client);
	SetBuiltinVoteResultCallback(g_vote, SettingsVoteResult);
	if (!DisplayBuiltinVote(g_vote, players, count, 15))
	{
		if (g_vote != null && IsValidHandle(g_vote)) delete g_vote;
		return;
	}
	FakeClientCommand(client, "Vote Yes");
}

public void SettingsVoteResult(Handle vote, int numVotes, int numClients, const int[][] clientInfo, int numItems, const int[][] itemInfo)
{
	bool passed;
	for (int i = 0; i < numItems; i++)
		if (itemInfo[i][BUILTINVOTEINFO_ITEM_INDEX] == BUILTINVOTES_VOTE_YES && itemInfo[i][BUILTINVOTEINFO_ITEM_VOTES] > numVotes / 2) passed = true;
	if (!passed)
	{
		DisplayBuiltinVoteFail(vote, BuiltinVoteFail_Loses);
		return;
	}
	char map[64];
	MapRules_CurrentMap(map, sizeof(map));
	bool current;
	if (vote != g_vote || g_voteRound != g_roundSerial || !StrEqual(map, g_voteMap) || !GetSetting(g_voteKey, true, current) || current != g_voteOriginal || !ApplySetting(g_voteKey, g_voteValue))
	{
		DisplayBuiltinVoteFail(vote, BuiltinVoteFail_Generic);
		return;
	}
	char message[128];
	FormatEx(message, sizeof(message), "%T", "MapMenuVotePassed", LANG_SERVER);
	DisplayBuiltinVotePass(vote, message);
}

public void SettingsVoteHandler(Handle vote, BuiltinVoteAction action, int param1, int param2)
{
	if (action == BuiltinVoteAction_End)
	{
		if (g_vote == vote) g_vote = null;
		delete vote;
	}
	else if (action == BuiltinVoteAction_Cancel) DisplayBuiltinVoteFail(vote, view_as<BuiltinVoteFailReason>(param1));
}