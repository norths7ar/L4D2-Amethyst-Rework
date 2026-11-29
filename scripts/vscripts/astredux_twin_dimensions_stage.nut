// Norths7ar: replace Twin Dimensions' timed onslaught with two panic waves.
// Stripper opens the passage at 40s; remaining infected can finish independently.
DirectorOptions <-
{
	A_CustomFinale1 = 0 // PANIC
	A_CustomFinaleValue1 = 2

	ProhibitBosses = true
	PreferredMobDirection = SPAWN_ANYWHERE
	CommonLimit = 25
	MegaMobSize = 20
	MobSpawnMinTime = 500
	MobSpawnMaxTime = 600
}
