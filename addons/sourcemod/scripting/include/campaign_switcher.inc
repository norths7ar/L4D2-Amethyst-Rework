#if defined _campaign_switcher_included
 #endinput
#endif
#define _campaign_switcher_included

#include <sourcemod>

/** Schedule the existing next-campaign vote winner/fallback after a real endpoint. */
native bool CampaignSwitcher_CompleteCampaign();

public SharedPlugin __pl_campaign_switcher =
{
	name = "campaign_switcher",
	file = "campaign_switcher.smx",
	required = 1
};
