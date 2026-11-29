// Norths7ar: replace Twin Dimensions' timed onslaught with three panic waves.
// Stripper opens the passage at 60s; remaining infected can finish independently.
// Retain the map's 20-infected batch size; AstRedux profiles can cap it further.
DirectorOptions <-
{
	A_CustomFinale1 = 0 // PANIC
	A_CustomFinaleValue1 = 3

	ProhibitBosses = true
	PreferredMobDirection = SPAWN_ANYWHERE
	CommonLimit = 25
	MegaMobSize = 20
	MobSpawnMinTime = 500
	MobSpawnMaxTime = 600
}
