#if defined _ai_damagefix_included
 #endinput
#endif
#define _ai_damagefix_included

// Synchronous, read-only evidence for a pouncing AI Hunter's incoming damage.
// Emitted before the skeet fix replaces damage with remaining HP. This is not
// a death notification and does not guarantee that later hooks accept the hit.
forward void AIDamageFix_OnHunterPounceDamage(int victim, int attacker, int inflictor,
    float damage, int damageType, int threshold);
