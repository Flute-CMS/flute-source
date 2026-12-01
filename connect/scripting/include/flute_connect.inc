#if defined _flute_connect_included
	#endinput
#endif
#define _flute_connect_included

/**
 * Id of the current match (16 lowercase hex chars), new on every map start: the same id FluteSourceConnect sends
 * to the site as match.id, match_id of its events and of chat.report.
 *
 * @return  false (buffer set to "") when there is no match: between maps or before the first map start.
 */
native bool FluteConnect_GetMatchId(char[] buffer, int maxlen);

public SharedPlugin __pl_flute_connect =
{
	name = "flute_connect",
	file = "flute_connect.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_flute_connect_SetNTVOptional()
{
	MarkNativeAsOptional("FluteConnect_GetMatchId");
}
#endif
