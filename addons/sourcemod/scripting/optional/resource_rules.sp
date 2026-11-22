/*
	SourcePawn is Copyright (C) 2006-2008 AlliedModders LLC.  All rights reserved.
	SourceMod is Copyright (C) 2006-2008 AlliedModders LLC.  All rights reserved.
	Pawn and SMALL are Copyright (C) 1997-2008 ITB CompuPhase.
	Source is Copyright (C) Valve Corporation.
	All trademarks are property of their respective owners.

	This program is free software: you can redistribute it and/or modify it
	under the terms of the GNU General Public License as published by the
	Free Software Foundation, either version 3 of the License, or (at your
	option) any later version.

	This program is distributed in the hope that it will be useful, but
	WITHOUT ANY WARRANTY; without even the implied warranty of
	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
	General Public License for more details.

	You should have received a copy of the GNU General Public License along
	with this program.  If not, see <http://www.gnu.org/licenses/>.
*/

/*
 * Map resource handling based on ProdigySim's L4D2 Weapon Rules and
 * l4d2util/Confogl weapon conversion code (GPL-3.0-or-later).
 * Existing weapon identification and round/config readiness are retained.
 */
#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#undef REQUIRE_EXTENSIONS
#include <dhooks>
#define REQUIRE_EXTENSIONS
#include <entitylump>
#include <imatchext>
#include <left4dhooks>
#include <map_rules>
#include <map_rules_api>
#include <l4d2_saferoom_detect>
#include <confogl>
#define L4D2UTIL_STOCKS_ONLY 1
#include <l4d2util>

StringMap g_rules;
StringMap g_mapEntries;
StringMap g_playerEquipment;
ConVar g_rulesFile;
bool g_roundReady, g_configsReady, g_creating;
bool g_policyFile, g_directorReady, g_initializationPending;
bool g_replayingSupplies;
ArrayList g_replayedSupplies;
int g_roundGeneration;
bool g_mapGrenadeAllowed;
bool g_mapPermissionsReady;
StringMap g_objectiveResources;
int g_meleePickups;
bool g_limitPassPending;

#include "resource_rules/config.inc"
#include "resource_rules/finale_supplies.inc"
#include "resource_rules/cabinet_supplies.inc"
#include "resource_rules/scavenge_supplies.inc"
#include "resource_rules/spawns.inc"
#include "resource_rules/replacement.inc"
#include "resource_rules/limits.inc"
#include "resource_rules/distribution.inc"
#include "resource_rules/weapon_rules.inc"
#include "resource_rules/weapon_handling.inc"
#include "resource_rules/saferoom_items.inc"
#include "resource_rules/start_kits.inc"

public Plugin myinfo =
{
	name = "Map Resource Rules",
	author = "ProdigySim, norths7ar",
	description = "Owns map supplies, weapon replacements and map resource permissions.",
	version = "2.6.0"
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int maxlen)
{
	RegPluginLibrary("resource_rules");
	MapRules_MarkAPIsOptional();
	CreateNative("ResourceRules_GetGrenade", Native_GetGrenade);
	CreateNative("ResourceRules_SetGrenade", Native_SetGrenade);
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_rules = new StringMap();
	g_objectiveResources = new StringMap();
	g_playerEquipment = new StringMap();
	g_replayedSupplies = new ArrayList();
	InitPolicy();
	MapRules_Init();
	g_mapEntries = new StringMap();
	g_rulesFile = CreateConVar("resource_rules_file", "", "Resource policy file relative to SourceMod configs; empty uses the existing framework cvars and weapon rules.");
	FrameworkRules_Init();
	WI_OnModuleStart();
	SafeItems_Init();
	StartKits_Init();
	FinaleSupplies_Init();
	CabinetSupplies_Init();
	ScavengeSupplies_Init();
	HookEvent("round_start_pre_entity", RoundResetCb, EventHookMode_Pre);
	HookEvent("round_start_post_nav", DirectorReadyCb, EventHookMode_PostNoCopy);
	HookEvent("player_spawn", ResourceSurvivorReadyCb, EventHookMode_PostNoCopy);
	HookEvent("player_team", ResourceSurvivorReadyCb, EventHookMode_PostNoCopy);
}

public void OnMapStart()
{
	// Other OnMapInit listeners may have edited the map lump after ours.
	DetectObjectiveResources();
	for (int client = 1; client <= MaxClients; client++)
		if (IsClientInGame(client)) OnClientPutInServer(client);
	g_mapEntries.Clear();
	// The parsed map lump also retains duplicate output keys. Keep their
	// association by Hammer ID when a static resource needs a new class.
	for (int i = 0; i < EntityLump.Length(); i++)
	{
		EntityLumpEntry entry = EntityLump.Get(i);
		char id[24];
		if (entry.GetNextKey("hammerid", id, sizeof(id)) != -1) g_mapEntries.SetValue(id, i);
		delete entry;
	}
}

public void OnMapEnd()
{
	FinaleSupplies_MapEnd();
	// Round restarts may retain equipped entities; only a map change discards
	// their history. Stale references cannot match newly rebuilt supplies.
	g_playerEquipment.Clear();
	g_configsReady = false;
	ResetResourceRound();
	WI_OnMapEnd();
}

public void OnConfigsExecuted()
{
	LoadRules();
	if (!g_mapPermissionsReady) LoadMapPermissions();
	g_configsReady = true;
	QueueResourceInitialization();
}

public void RoundResetCb(Event event, const char[] name, bool dontBroadcast)
{
	// Invalidate the previous round before CleanUpMap rebuilds its entities.
	// post_nav is dispatched inside round_start; resetting in its Post hook
	// would erase the Director notification belonging to this new round.
	ResetResourceRound();
	if (g_configsReady) LoadMapPermissions();
}

void ResetResourceRound()
{
	g_mapPermissionsReady = false;
	g_mapGrenadeAllowed = false;
	FinaleSupplies_Reset();
	CabinetSupplies_Reset();
	ScavengeSupplies_Reset();
	g_resourceDecisions.Clear();
	g_distributionWarnings.Clear();
	g_replayedSupplies.Clear();
	g_roundReady = false;
	g_directorReady = false;
	g_initializationPending = false;
	g_limitPassPending = false;
	g_replayingSupplies = false;
	g_roundGeneration++;
}

public void DirectorReadyCb(Event event, const char[] name, bool dontBroadcast)
{
	// The engine's synchronous event listeners have finished selecting resources.
	g_directorReady = true;
	QueueResourceInitialization();
}

public void ResourceSurvivorReadyCb(Event event, const char[] name, bool dontBroadcast)
{
	// Finale classification may still be waiting for the opening survivors.
	// Queueing leaves spawn/team dispatch before reading their positions.
	QueueResourceInitialization();
}

void QueueResourceInitialization()
{
	if (!g_configsReady || !g_directorReady || g_roundReady || g_initializationPending) return;
	g_initializationPending = true;
	// Leave event/config dispatch before replacing the Director's selected entities.
	RequestFrame(InitializeResources, g_roundGeneration);
}

public void InitializeResources(int generation)
{
	if (generation != g_roundGeneration) return;
	g_replayingSupplies = LGO_ItemTrackingWillReplay();
	if (!FinaleSupplies_Begin())
	{
		// Do not delete unclassified kits or record an incomplete item snapshot.
		// Spawn/team events retry once opening positions become available.
		g_replayingSupplies = false;
		g_initializationPending = false;
		return;
	}
	g_roundReady = true;
	if (g_policyFile) ScanResources();
	else
	{
		StartKits_RoundStart();
		FrameworkRules_Scan();
		WI_RoundStartLoop(null);
	}

	// On the first round, limit before recording; on replay, restore before limiting.
	bool replay = g_replayingSupplies;
	if (g_policyFile && !replay) ApplyLimits();
	else if (!g_policyFile) SafeItems_Run();
	// Restored items are already selected: do not hook their creation for replacement.
	g_creating = true;
	LGO_RunItemTracking(!g_policyFile);
	g_creating = false;
	g_replayingSupplies = false;
	if (g_policyFile && replay) ApplyLimits();
	g_initializationPending = false;
}

public void LGO_OnItemReplayed(int entity, int previousRef)
{
	if (g_policyFile) g_replayedSupplies.Push(EntIndexToEntRef(entity));
	if (g_policyFile) FinaleSupplies_Replayed(entity, previousRef);
}

bool IsReplayedSupply(int entity)
{
	return g_replayedSupplies.FindValue(EntIndexToEntRef(entity)) != -1;
}

void LoadMapPermissions()
{
	g_mapGrenadeAllowed = MapRules_Enabled() && ReadGrenadePermission();
	g_mapPermissionsReady = true;
}

bool ReadGrenadePermission()
{
	KeyValues rules = MapRules_Load();
	if (rules == null) return false;
	char map[64];
	MapRules_CurrentMap(map, sizeof(map));
	bool allowed = MapRules_ReadInt(rules, map, "grenade_launcher", 0) != 0;
	delete rules;
	return allowed;
}

public any Native_GetGrenade(Handle plugin, int numParams)
{
	return GetNativeCell(1) ? ReadGrenadePermission() : g_mapGrenadeAllowed;
}

public any Native_SetGrenade(Handle plugin, int numParams)
{
	if (!MapRules_Enabled()) return false;
	// Latch next round; a permission change cannot restore deleted map supplies.
	return MapRules_SaveInt("grenade_launcher", GetNativeCell(1) ? 1 : 0);
}

bool IsAllowed(const char[] name)
{
	if (StrEqual(name, "grenade_launcher")) return g_mapGrenadeAllowed;
	if (IsExplosiveResource(name))
	{
		int detected;
		return g_objectiveResources.GetValue(name, detected)
			|| (GetFeatureStatus(FeatureType_Native, "EntityRules_GetExplosives") == FeatureStatus_Available && EntityRules_GetExplosives());
	}
	return false;
}

bool IsExplosiveResource(const char[] name)
{
	return StrEqual(name, "gascan") || StrEqual(name, "fireworkcrate")
		|| StrEqual(name, "propanetank") || StrEqual(name, "oxygentank");
}

void DetectObjectiveResources()
{
	g_objectiveResources.Clear();
	for (int i = 0; i < EntityLump.Length(); i++)
	{
		EntityLumpEntry entry = EntityLump.Get(i);
		char classname[64], weapon[64];
		entry.GetNextKey("classname", classname, sizeof(classname));
		if (StrEqual(classname, "trigger_active_weapon_detect")
			&& entry.GetNextKey("weaponclassname", weapon, sizeof(weapon)) != -1
			&& strncmp(weapon, "weapon_", 7) == 0 && IsExplosiveResource(weapon[7]))
			g_objectiveResources.SetValue(weapon[7], 1);
		delete entry;
	}
}

public void OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_WeaponEquipPost, RememberPlayerEquipment);
	SDKHook(client, SDKHook_WeaponDropPost, RememberPlayerEquipment);
}

public void RememberPlayerEquipment(int client, int weapon)
{
	if (weapon <= MaxClients || !IsValidEntity(weapon)) return;
	char key[16];
	IntToString(EntIndexToEntRef(weapon), key, sizeof(key));
	g_playerEquipment.SetValue(key, 1);
}

bool IsPlayerEquipment(int entity)
{
	// Ownership persists through transfers and drops. Entity references prevent
	// a recycled edict from inheriting the previous weapon's exemption.
	char key[16];
	IntToString(EntIndexToEntRef(entity), key, sizeof(key));
	int marked;
	if (g_playerEquipment.GetValue(key, marked)) return true;
	if (!HasEntProp(entity, Prop_Send, "m_hOwnerEntity")) return false;
	int owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
	if (owner <= 0) return false;
	if (owner <= MaxClients) RememberPlayerEquipment(owner, entity);
	return true;
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (!g_policyFile || g_creating || entity <= MaxClients) return;
	CabinetSupplies_Created(entity, classname);
	if (strncmp(classname, "weapon_", 7) == 0 || strncmp(classname, "upgrade_", 8) == 0
		|| strncmp(classname, "prop_", 5) == 0)
	{
		SDKHook(entity, SDKHook_SpawnPost, ResourceSpawned);
	}
}

public void ResourceSpawned(int entity)
{
	// Initial map resources are handled together after the Director's event.
	if (!g_roundReady) return;
	// Give the caller time to equip a newly created weapon or finish setting
	// its model. Ent references avoid processing an edict reused meanwhile.
	DataPack data = new DataPack();
	data.WriteCell(g_roundGeneration);
	data.WriteCell(EntIndexToEntRef(entity));
	RequestFrame(ProcessSpawnedResource, data);
}

public void ProcessSpawnedResource(DataPack data)
{
	data.Reset();
	int generation = data.ReadCell();
	int reference = data.ReadCell();
	delete data;
	if (generation != g_roundGeneration) return;
	int entity = EntRefToEntIndex(reference);
	if (entity != INVALID_ENT_REFERENCE && g_configsReady && g_roundReady)
	{
		if (IsPlayerEquipment(entity)) return;
		char name[64];
		GetResourceName(entity, name, sizeof(name));
		if (!name[0]) return; // Decorative/glow props do not change the supply pool.
		if (FinaleSupplies_Queue(entity, name)) return;
		ProcessResource(entity);
		QueueLimitPass();
	}
}

void ScanResources()
{
	if (!g_policyFile) return;
	FinaleSupplies_Scan();
	// Edict slots can have holes; entity count is not the highest valid index.
	for (int entity = MaxClients + 1; entity < GetMaxEntities(); entity++)
		if (IsValidEntity(entity)) ProcessResource(entity);
	QueueLimitPass();
}

public void OnEntityDestroyed(int entity)
{
	FinaleSupplies_Destroyed(entity);
	CabinetSupplies_Destroyed(entity);
	ScavengeSupplies_Destroyed(entity);
}
