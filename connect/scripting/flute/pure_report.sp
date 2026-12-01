// Report limits, chat lines and UTC timestamps: no SourceMod natives, so the pure tests run them in spshell.

#define REPORT_LOG_SIZE 64

// Reports filed on this server, oldest first; players by Steam account id, so a reconnect keeps the limits.
enum struct ReportLog
{
	int reporter[REPORT_LOG_SIZE];
	int target[REPORT_LOG_SIZE];
	int at[REPORT_LOG_SIZE];
	int count;

	// Seconds left before `who` may report `whom`; 0 = now. sameTarget = the wait comes from the per-target limit.
	int Wait(int who, int whom, int now, int sameSeconds, int maxReports, int windowSeconds, bool &sameTarget)
	{
		sameTarget = false;
		int last = -1, oldest = -1, recent = 0;
		for (int i = 0; i < this.count; i++)
		{
			if (this.reporter[i] != who)
			{
				continue;
			}
			if (this.target[i] == whom)
			{
				last = this.at[i];
			}
			if (now - this.at[i] < windowSeconds)
			{
				if (oldest == -1)
				{
					oldest = this.at[i];
				}
				recent++;
			}
		}
		if (last != -1 && now - last < sameSeconds)
		{
			sameTarget = true;
			return sameSeconds - (now - last);
		}
		if (recent >= (maxReports > 1 ? maxReports : 1))
		{
			return windowSeconds - (now - oldest);
		}
		return 0;
	}

	// Forgets what is older than keepSeconds; when full, the oldest goes.
	void Add(int who, int whom, int now, int keepSeconds)
	{
		int kept = 0;
		for (int i = 0; i < this.count; i++)
		{
			if (now - this.at[i] < keepSeconds && this.count - i < REPORT_LOG_SIZE)
			{
				this.reporter[kept] = this.reporter[i];
				this.target[kept] = this.target[i];
				this.at[kept] = this.at[i];
				kept++;
			}
		}
		this.reporter[kept] = who;
		this.target[kept] = whom;
		this.at[kept] = now;
		this.count = kept + 1;
	}
}

enum struct ChatLine
{
	int at;
	bool team;
	char text[256];
}

// "2026-09-23T12:00:00Z" for a unix time ≥ 0 (Howard Hinnant's civil_from_days).
stock void FormatIso8601(int t, char[] out, int maxlen)
{
	int secs = t % 86400;
	int z = t / 86400 + 719468;
	int era = z / 146097;
	int doe = z - era * 146097;
	int yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
	int doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
	int mp = (5 * doy + 2) / 153;
	int d = doy - (153 * mp + 2) / 5 + 1;
	int m = mp < 10 ? mp + 3 : mp - 9;
	int y = yoe + era * 400 + (m <= 2 ? 1 : 0);

	char s[21] = "0000-00-00T00:00:00Z";
	PutDigits(s, 0, y, 4);
	PutDigits(s, 5, m, 2);
	PutDigits(s, 8, d, 2);
	PutDigits(s, 11, secs / 3600, 2);
	PutDigits(s, 14, secs / 60 % 60, 2);
	PutDigits(s, 17, secs % 60, 2);
	StrAppend(out, 0, maxlen, s);
}

stock void PutDigits(char[] s, int pos, int value, int width)
{
	for (int i = pos + width - 1; i >= pos; i--)
	{
		s[i] = '0' + value % 10;
		value /= 10;
	}
}
