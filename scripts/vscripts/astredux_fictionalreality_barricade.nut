// Fictional Reality barricade panic, adapted from Margevonn's map script.
// Norths7ar: exactly two waves; Tank and passage timing belong to Stripper.
// Population sizes retain the map settings and are capped by AstRedux profiles.

Msg("Initiating AstRedux Fictional Reality barricade event!\n");
local difficulty = Convars.GetStr("z_difficulty").tolower();

DirectorOptions <-
{
    A_CustomFinale1 = 0 // PANIC
    A_CustomFinaleValue1 = 2

    CommonLimit = 30
    MegaMobSize = 200
    SpecialRespawnInterval = 60
    MaxSpecials = 2

    MobSpawnMinTime = 500
    MobSpawnMaxTime = 600
}

if (difficulty == "normal")
{
    DirectorOptions.CommonLimit = 40;
    DirectorOptions.MegaMobSize = 250;
    DirectorOptions.SpecialRespawnInterval = 55;
    DirectorOptions.MaxSpecials = 2;
}
else
{
    if (difficulty == "easy")
    {
        DirectorOptions.CommonLimit = 50;
        DirectorOptions.MegaMobSize = 330;
        DirectorOptions.SpecialRespawnInterval = 50;
        DirectorOptions.MaxSpecials = 3;
    }
}