// What the plugin lets through, kept free of SourceMod natives for tests/flute_pure_test.sp: the site URL it talks
// to and the raw console lines it runs.

stock bool HasPrefix(const char[] s, const char[] prefix)
{
	for (int i = 0; prefix[i] != 0; i++)
	{
		if (s[i] != prefix[i])
		{
			return false;
		}
	}
	return true;
}

// True with the reason in problem when the plugin must not talk to url. Plain http shows every request and answer
// to whoever sits on the way.
stock bool SiteUrlProblem(const char[] url, bool allowHttp, const char[] httpFlag, char[] problem, int maxlen)
{
	problem[0] = 0;
	int host;
	if (HasPrefix(url, "https://"))
	{
		host = 8;
	}
	else if (HasPrefix(url, "http://") && allowHttp)
	{
		host = 7;
	}
	else
	{
		if (!HasPrefix(url, "http://"))
		{
			StrAppend(problem, 0, maxlen, "the site URL must start with https://");
			return true;
		}
		int n = StrAppend(problem, 0, maxlen, "http:// is refused: use https://, or ");
		n = StrAppend(problem, n, maxlen, httpFlag);
		StrAppend(problem, n, maxlen, " 1 for a site on this machine");
		return true;
	}
	if (url[host] == 0 || url[host] == '/')
	{
		StrAppend(problem, 0, maxlen, "the site URL has no host");
		return true;
	}
	for (int i = 0; url[i] != 0; i++)
	{
		if (url[i] <= ' ' || url[i] == '"')
		{
			StrAppend(problem, 0, maxlen, "the site URL contains a space or a quote");
			return true;
		}
	}
	return false;
}

// Raw commands refused whatever command_blacklist says: they run other commands, load code or change how the
// plugin talks to the site.
#define RAW_ALWAYS_BLOCKED "alias,exec,execifexists,bind,rcon_password,rcon,sv_cheats,meta,plugin_load,plugin_unload,sm plugins,sm exts,sm_rcon,sm_execcfg,sm_cvar,sm_flute_setup,flute_url,flute_token,flute_allow_http,flute_allow_raw,flute_allow_admin_groups"

#define FLAG_RCON (1 << 12) // SourceMod ADMFLAG_RCON, 'm'
#define FLAG_ROOT (1 << 14) // SourceMod ADMFLAG_ROOT, 'z'

// Admin flags only flute_allow_admin_groups lets the site hand out: whoever holds them runs anything on the server.
stock bool IsPrivilegedFlags(int flags)
{
	return (flags & (FLAG_RCON | FLAG_ROOT)) != 0;
}

#define ARG_REASON_MAX 128
#define ARG_NAME_MAX 64

// Makes site or player text safe inside a quoted console argument: control characters and DEL dropped (a line
// break would start a command of its own), " ; \ turned into ' , /, { } into ( ) so a value never reads as a
// placeholder of the template it goes into, and the rest cut to limit bytes on a UTF-8 character boundary.
stock void CleanArg(char[] s, int limit)
{
	int n = 0, next = 0;
	for (int i = 0; s[i] != 0; i++)
	{
		int c = s[i] & 0xFF;
		if (c < ' ' || c == 0x7F)
		{
			continue;
		}
		if (n >= limit)
		{
			next = c;
			break;
		}
		switch (c)
		{
			case '"': c = '\'';
			case ';': c = ',';
			case '\\': c = '/';
			case '{': c = '(';
			case '}': c = ')';
		}
		s[n++] = c;
	}
	if ((next & 0xC0) == 0x80)
	{
		while (n > 0 && (s[n - 1] & 0xC0) == 0x80)
		{
			n--;
		}
		if (n > 0 && (s[n - 1] & 0xC0) == 0xC0)
		{
			n--;
		}
	}
	s[n] = 0;
}

// Appends c folded: ASCII lower case, quotes dropped, a run of whitespace, control characters (\0 to space) and
// DEL one space, none leading. False when it does not fit.
stock bool FoldChar(char[] buf, int &n, int maxlen, int c)
{
	c &= 0xFF;
	if (c == 0x7F)
	{
		c = ' ';
	}
	if (c == '"' || (c <= ' ' && (n == 0 || buf[n - 1] == ' ')))
	{
		return true;
	}
	if (n >= maxlen - 1)
	{
		return false;
	}
	buf[n++] = c <= ' ' ? ' ' : (c >= 'A' && c <= 'Z' ? c + 32 : c);
	buf[n] = 0;
	return true;
}

stock void TrimFolded(char[] buf, int &n)
{
	if (n > 0 && buf[n - 1] == ' ')
	{
		n--;
	}
	buf[n] = 0;
}

// The engine runs every ;- or line-separated statement of a line, and its first word is the command even when
// quoted. The line is cut at every ; (inside quotes too: that only checks more), folded as FoldChar does, and a
// rule matches a statement equal to it or starting with it plus a space. A statement too long to check is refused.
stock bool FindBlocked(const char[] line, const char[] blacklist, char[] rule, int ruleLen)
{
	char statement[1024];
	int n = 0;
	for (int i = 0; ; i++)
	{
		int c = line[i];
		if (c == 0 || c == ';' || c == '\n' || c == '\r')
		{
			TrimFolded(statement, n);
			if (n > 0 && MatchesRule(statement, n, blacklist, rule, ruleLen))
			{
				return true;
			}
			n = 0;
			if (c == 0)
			{
				return false;
			}
		}
		else if (!FoldChar(statement, n, sizeof(statement), c))
		{
			StrAppend(rule, 0, ruleLen, "statement too long");
			return true;
		}
	}
}

stock bool MatchesRule(const char[] statement, int n, const char[] blacklist, char[] rule, int ruleLen)
{
	char folded[64];
	int len = 0;
	for (int i = 0; ; i++)
	{
		int c = blacklist[i];
		if (c == 0 || c == ',')
		{
			TrimFolded(folded, len);
			if (len > 0 && n >= len && (n == len || statement[len] == ' ') && HasPrefix(statement, folded))
			{
				StrAppend(rule, 0, ruleLen, folded);
				return true;
			}
			len = 0;
			if (c == 0)
			{
				return false;
			}
		}
		else
		{
			FoldChar(folded, len, sizeof(folded), c); // a rule cut short only matches more
		}
	}
}
