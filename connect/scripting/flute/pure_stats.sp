// Counters of player.stats and words of player.death tags, as JSON text: no SourceMod natives, so the pure
// tests check the exact output in spshell.

enum
{
	Stat_Shots,
	Stat_Hits,
	Stat_Damage,
	Stat_Mvp,
	Stat_BombsPlanted,
	Stat_BombsDefused,
	Stat_BombsExploded,
	Stat_Hostages,
	Stat_Teamkills,
	Stat_Suicides,
	STAT_COUNT
};

static const char STAT_WORDS[STAT_COUNT][] =
{
	"shots", "hits", "damage", "mvp", "bombs_planted", "bombs_defused", "bombs_exploded", "hostages", "teamkills", "suicides"
};

#define STAT_MAX 999999999 // the site takes a counter below 10^9

enum
{
	Tag_FirstBlood = 1 << 0,
	Tag_NoScope = 1 << 1,
	Tag_ThruSmoke = 1 << 2,
	Tag_Wallbang = 1 << 3,
	Tag_Blind = 1 << 4,
	Tag_Domination = 1 << 5,
	Tag_Revenge = 1 << 6
};

static const char TAG_WORDS[][] =
{
	"first_blood", "no_scope", "thru_smoke", "wallbang", "blind", "domination", "revenge"
};

stock void StatAdd(int[] counters, int stat, int amount)
{
	if (amount <= 0)
	{
		return;
	}
	counters[stat] = amount >= STAT_MAX - counters[stat] ? STAT_MAX : counters[stat] + amount;
}

// {"shots":41,"hits":12}: only the counters that moved, which are then reset. Returns how many were written.
stock int StatsTake(int[] counters, char[] out, int maxlen)
{
	int n = StrAppend(out, 0, maxlen, "{"), words = 0;
	for (int i = 0; i < STAT_COUNT; i++)
	{
		if (counters[i] <= 0)
		{
			continue;
		}
		if (words++ > 0)
		{
			n = StrAppend(out, n, maxlen, ",");
		}
		n = StrAppend(out, n, maxlen, "\"");
		n = StrAppend(out, n, maxlen, STAT_WORDS[i]);
		n = StrAppend(out, n, maxlen, "\":");
		n = StrAppendInt(out, n, maxlen, counters[i]);
		counters[i] = 0;
	}
	StrAppend(out, n, maxlen, "}");
	return words;
}

// ["first_blood","wallbang"] in protocol order; returns how many words.
stock int DeathTagsJson(int tags, char[] out, int maxlen)
{
	int n = StrAppend(out, 0, maxlen, "["), words = 0;
	for (int i = 0; i < sizeof(TAG_WORDS); i++)
	{
		if (!(tags & (1 << i)))
		{
			continue;
		}
		if (words++ > 0)
		{
			n = StrAppend(out, n, maxlen, ",");
		}
		n = StrAppend(out, n, maxlen, "\"");
		n = StrAppend(out, n, maxlen, TAG_WORDS[i]);
		n = StrAppend(out, n, maxlen, "\"");
	}
	StrAppend(out, n, maxlen, "]");
	return words;
}

// "s-<run>-<span>-<steam>": the span is a number the plugin never reuses within a run, so a batch sent again
// keeps its ids and two spans of one player never share one.
stock void StatsEventId(const char[] run, int span, const char[] steam, char[] out, int maxlen)
{
	int n = StrAppend(out, 0, maxlen, "s-");
	n = StrAppend(out, n, maxlen, run);
	n = StrAppend(out, n, maxlen, "-");
	n = StrAppendInt(out, n, maxlen, span);
	n = StrAppend(out, n, maxlen, "-");
	StrAppend(out, n, maxlen, steam);
}

// Counter-Strike weapon names ("knife", "weapon_knife_t", "hegrenade", "inferno"): a knife swing, a throw or the
// bomb is not a shot, or the hit rate would mean nothing.
stock bool IsShotWeapon(const char[] weapon)
{
	static const char notShots[][] = { "knife", "bayonet", "grenade", "flashbang", "decoy", "molotov", "inferno", "c4" };
	for (int i = 0; i < sizeof(notShots); i++)
	{
		if (HasPart(weapon, notShots[i]))
		{
			return false;
		}
	}
	return weapon[0] != 0;
}

stock bool HasPart(const char[] s, const char[] part)
{
	for (int i = 0; s[i] != 0; i++)
	{
		int k = 0;
		while (part[k] != 0 && s[i + k] == part[k])
		{
			k++;
		}
		if (part[k] == 0)
		{
			return true;
		}
	}
	return false;
}

stock int StrAppendInt(char[] dest, int pos, int maxlen, int value)
{
	char digits[12];
	int d = sizeof(digits) - 1;
	digits[d] = 0;
	do
	{
		digits[--d] = '0' + value % 10;
		value /= 10;
	}
	while (value > 0 && d > 0);
	return StrAppend(dest, pos, maxlen, digits[d]);
}
