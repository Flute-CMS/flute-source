// Pure SourcePawn helpers: no SourceMod natives, so tests/flute_pure_test.sp runs them in the
// bare SourcePawn VM (spshell). SHA-256 per FIPS 180-4, HMAC per RFC 2104.

static const int SHA256_K[64] =
{
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
};

enum struct Sha256
{
	int h[8];
	int buf[64];   // one byte per cell
	int bufLen;
	int total;     // bytes; bodies are far below 512 MB so the bit length fits 32 bits

	void Init()
	{
		this.h[0] = 0x6a09e667; this.h[1] = 0xbb67ae85; this.h[2] = 0x3c6ef372; this.h[3] = 0xa54ff53a;
		this.h[4] = 0x510e527f; this.h[5] = 0x9b05688c; this.h[6] = 0x1f83d9ab; this.h[7] = 0x5be0cd19;
		this.bufLen = 0;
		this.total = 0;
	}

	void Block()
	{
		int w[64];
		for (int i = 0; i < 16; i++)
		{
			w[i] = (this.buf[i * 4] << 24) | (this.buf[i * 4 + 1] << 16) | (this.buf[i * 4 + 2] << 8) | this.buf[i * 4 + 3];
		}
		for (int i = 16; i < 64; i++)
		{
			int s0 = Ror(w[i - 15], 7) ^ Ror(w[i - 15], 18) ^ (w[i - 15] >>> 3);
			int s1 = Ror(w[i - 2], 17) ^ Ror(w[i - 2], 19) ^ (w[i - 2] >>> 10);
			w[i] = w[i - 16] + s0 + w[i - 7] + s1;
		}

		int a = this.h[0], b = this.h[1], c = this.h[2], d = this.h[3];
		int e = this.h[4], f = this.h[5], g = this.h[6], hh = this.h[7];
		for (int i = 0; i < 64; i++)
		{
			int S1 = Ror(e, 6) ^ Ror(e, 11) ^ Ror(e, 25);
			int ch = (e & f) ^ (~e & g);
			int t1 = hh + S1 + ch + SHA256_K[i] + w[i];
			int S0 = Ror(a, 2) ^ Ror(a, 13) ^ Ror(a, 22);
			int maj = (a & b) ^ (a & c) ^ (b & c);
			int t2 = S0 + maj;
			hh = g; g = f; f = e; e = d + t1;
			d = c; c = b; b = a; a = t1 + t2;
		}
		this.h[0] += a; this.h[1] += b; this.h[2] += c; this.h[3] += d;
		this.h[4] += e; this.h[5] += f; this.h[6] += g; this.h[7] += hh;
	}

	void Byte(int value)
	{
		this.buf[this.bufLen++] = value & 0xFF;
		this.total++;
		if (this.bufLen == 64)
		{
			this.Block();
			this.bufLen = 0;
		}
	}

	void String(const char[] s)
	{
		for (int i = 0; s[i] != 0; i++)
		{
			this.Byte(s[i]);
		}
	}

	// count raw bytes of data from offset from, NULs included; whole blocks skip the per-byte call.
	void Chars(const char[] data, int from, int count)
	{
		int i = from, end = from + count;
		while (i < end && this.bufLen != 0)
		{
			this.Byte(data[i++]);
		}
		for (; end - i >= 64; i += 64)
		{
			for (int k = 0; k < 64; k++)
			{
				this.buf[k] = data[i + k] & 0xFF;
			}
			this.total += 64;
			this.Block();
		}
		while (i < end)
		{
			this.Byte(data[i++]);
		}
	}

	void Bytes(const int[] data, int len)
	{
		for (int i = 0; i < len; i++)
		{
			this.Byte(data[i]);
		}
	}

	// out = 32 digest bytes, one per cell.
	void Final(int out[32])
	{
		int bits = this.total << 3;
		int hiBits = this.total >>> 29;
		this.Byte(0x80);
		while (this.bufLen != 56)
		{
			this.Byte(0);
		}
		this.Byte(hiBits >>> 24); this.Byte(hiBits >>> 16); this.Byte(hiBits >>> 8); this.Byte(hiBits);
		this.Byte(bits >>> 24); this.Byte(bits >>> 16); this.Byte(bits >>> 8); this.Byte(bits);
		for (int i = 0; i < 8; i++)
		{
			out[i * 4] = (this.h[i] >>> 24) & 0xFF;
			out[i * 4 + 1] = (this.h[i] >>> 16) & 0xFF;
			out[i * 4 + 2] = (this.h[i] >>> 8) & 0xFF;
			out[i * 4 + 3] = this.h[i] & 0xFF;
		}
	}
}

stock int Ror(int x, int n)
{
	return (x >>> n) | (x << (32 - n));
}

stock void BytesToHex(const int[] bytes, int len, char[] out)
{
	static const char digits[] = "0123456789abcdef";
	for (int i = 0; i < len; i++)
	{
		out[i * 2] = digits[(bytes[i] >>> 4) & 0xF];
		out[i * 2 + 1] = digits[bytes[i] & 0xF];
	}
	out[len * 2] = 0;
}

// out must hold 65 chars.
stock void Sha256Hex(const char[] s, char[] out)
{
	Sha256 ctx;
	ctx.Init();
	ctx.String(s);
	int d[32];
	ctx.Final(d);
	BytesToHex(d, 32, out);
}

// HMAC-SHA256 with an ASCII key of at most 64 bytes (the protocol key is exactly 64 hex chars). out: 65 chars.
stock void HmacSha256Hex(const char[] key, const char[] message, char[] out)
{
	int k[64];
	for (int i = 0; i < 64 && key[i] != 0; i++)
	{
		k[i] = key[i] & 0xFF;
	}

	Sha256 inner;
	inner.Init();
	for (int i = 0; i < 64; i++)
	{
		inner.Byte(k[i] ^ 0x36);
	}
	inner.String(message);
	int innerDigest[32];
	inner.Final(innerDigest);

	Sha256 outer;
	outer.Init();
	for (int i = 0; i < 64; i++)
	{
		outer.Byte(k[i] ^ 0x5c);
	}
	outer.Bytes(innerDigest, 32);
	int d[32];
	outer.Final(d);
	BytesToHex(d, 32, out);
}

// Days since 1970-01-01 of a proleptic Gregorian date (Howard Hinnant's days_from_civil).
stock int DaysFromCivil(int y, int m, int d)
{
	if (m <= 2)
	{
		y -= 1;
	}
	int era = (y >= 0 ? y : y - 399) / 400;
	int yoe = y - era * 400;
	int mp = (m + 9) % 12;
	int doy = (153 * mp + 2) / 5 + d - 1;
	int doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
	return era * 146097 + doe - 719468;
}

stock int ReadDigits(const char[] s, int pos, int count)
{
	int v = 0;
	for (int i = pos; i < pos + count; i++)
	{
		if (s[i] < '0' || s[i] > '9')
		{
			return -1;
		}
		v = v * 10 + (s[i] - '0');
	}
	return v;
}

// "2026-09-24T12:00:00+00:00", "…Z", "…+03:00", fractional seconds allowed. Returns unix seconds, -1 on garbage.
stock int ParseIso8601(const char[] s)
{
	for (int i = 0; i < 19; i++)
	{
		if (s[i] == 0)
		{
			return -1; // shorter than "YYYY-MM-DDTHH:MM:SS": never index past the terminator
		}
	}
	int y = ReadDigits(s, 0, 4), mo = ReadDigits(s, 5, 2), d = ReadDigits(s, 8, 2);
	int h = ReadDigits(s, 11, 2), mi = ReadDigits(s, 14, 2), se = ReadDigits(s, 17, 2);
	if (y < 0 || mo < 1 || d < 1 || h < 0 || mi < 0 || se < 0 || s[4] != '-' || s[7] != '-' || (s[10] != 'T' && s[10] != ' '))
	{
		return -1;
	}

	int ts = DaysFromCivil(y, mo, d) * 86400 + h * 3600 + mi * 60 + se;
	int p = 19;
	if (s[p] == '.')
	{
		p++;
		while (s[p] >= '0' && s[p] <= '9')
		{
			p++;
		}
	}
	if (s[p] == '+' || s[p] == '-')
	{
		int oh = ReadDigits(s, p + 1, 2), om = ReadDigits(s, p + 4, 2);
		if (oh < 0 || om < 0)
		{
			return -1;
		}
		int offset = oh * 3600 + om * 60;
		ts += (s[p] == '+') ? -offset : offset;
	}
	return ts;
}

// SteamID64 decimal string → 32-bit account id (unsigned, may read negative as a signed int).
// Returns 0 for anything that is not an individual-account SteamID64.
stock int SteamId64ToAccountId(const char[] s)
{
	int len = 0;
	while (s[len] != 0)
	{
		if (s[len] < '0' || s[len] > '9')
		{
			return 0;
		}
		len++;
	}
	if (len != 17)
	{
		return 0;
	}
	// value = high * 1e9 + low; base 76561197960265728 = 76561197 * 1e9 + 960265728
	int high = ReadDigits(s, 0, 8), low = ReadDigits(s, 8, 9);
	int dh = high - 76561197;
	if (dh < 0 || dh > 4)
	{
		return 0;
	}
	return dh * 1000000000 + (low - 960265728); // wraps like unsigned 32-bit arithmetic
}

// Steam2 "STEAM_X:Y:Z", Steam3 "[U:1:N]" / "U:1:N" or a SteamID64 → account id; 0 for anything else.
stock int SteamToAccountId(const char[] s)
{
	int p = (s[0] == '[') ? 1 : 0;
	if (s[p] == 'U' && s[p + 1] == ':' && s[p + 2] == '1' && s[p + 3] == ':')
	{
		return ReadAccount(s, p + 4, 1, 0);
	}
	if (s[0] == 'S' && s[1] == 'T' && s[2] == 'E' && s[3] == 'A' && s[4] == 'M' && s[5] == '_'
		&& s[6] >= '0' && s[6] <= '5' && s[7] == ':' && (s[8] == '0' || s[8] == '1') && s[9] == ':')
	{
		return ReadAccount(s, 10, 2, s[8] - '0');
	}
	return SteamId64ToAccountId(s);
}

// Digits from pos up to the end (or a closing bracket) as digits * scale + add; 0 on anything else.
stock int ReadAccount(const char[] s, int pos, int scale, int add)
{
	int v = 0, i = pos;
	for (; s[i] >= '0' && s[i] <= '9'; i++)
	{
		v = v * 10 + (s[i] - '0');
	}
	if (i == pos || (s[i] != 0 && !(s[i] == ']' && s[i + 1] == 0)))
	{
		return 0;
	}
	return v * scale + add;
}

// Same time whatever the strings hold: a signature is compared with this, never with StrEqual.
stock bool SameString(const char[] a, const char[] b)
{
	int diff = 0, i = 0;
	for (; a[i] != 0 && b[i] != 0; i++)
	{
		diff |= a[i] ^ b[i];
	}
	return (diff | a[i] | b[i]) == 0;
}

stock int StrAppend(char[] dest, int pos, int maxlen, const char[] src)
{
	for (int i = 0; src[i] != 0 && pos < maxlen - 1; i++)
	{
		dest[pos++] = src[i];
	}
	dest[pos] = 0;
	return pos;
}

// "sha256=<hex>" the site puts on an answer to the request that carried `nonce`. key = Sha256Hex(token);
// out must hold 72 chars.
stock void AnswerSignature(const char[] key, const char[] nonce, int status, const char[] body, char[] out)
{
	char hash[65], digits[12], message[192];
	Sha256Hex(body, hash);
	int d = sizeof(digits) - 1;
	digits[d] = 0;
	do
	{
		digits[--d] = '0' + status % 10;
		status /= 10;
	}
	while (status > 0 && d > 0);

	int n = StrAppend(message, 0, sizeof(message), "response\n");
	n = StrAppend(message, n, sizeof(message), nonce);
	n = StrAppend(message, n, sizeof(message), "\n");
	n = StrAppend(message, n, sizeof(message), digits[d]);
	n = StrAppend(message, n, sizeof(message), "\n");
	StrAppend(message, n, sizeof(message), hash);

	StrAppend(out, 0, 8, "sha256=");
	HmacSha256Hex(key, message, out[7]);
}

// What a request signature covers. The nonce is part of it, so an answer signed for that nonce cannot be fetched
// with a request of somebody else's.
stock void RequestMessage(const char[] ts, const char[] method, const char[] target, const char[] bodyHash, const char[] nonce, char[] out, int maxlen)
{
	int n = StrAppend(out, 0, maxlen, ts);
	n = StrAppend(out, n, maxlen, "\n");
	n = StrAppend(out, n, maxlen, method);
	n = StrAppend(out, n, maxlen, "\n");
	n = StrAppend(out, n, maxlen, target);
	n = StrAppend(out, n, maxlen, "\n");
	n = StrAppend(out, n, maxlen, bodyHash);
	n = StrAppend(out, n, maxlen, "\n");
	StrAppend(out, n, maxlen, nonce);
}

// X-Flute-Key of a token-less request: the first 32 hex of sha256(Sha256Hex(token)). One-way, so it reveals neither
// the token nor the key requests and answers are signed with. out must hold 33 chars.
stock void KeyId(const char[] token, char[] out)
{
	char key[65], hash[65];
	Sha256Hex(token, key);
	Sha256Hex(key, hash);
	hash[32] = 0;
	StrAppend(out, 0, 33, hash);
}

// Removes suffix from the end of s; true when it was there.
stock bool StripSuffix(char[] s, const char[] suffix)
{
	int n = 0, k = 0;
	while (s[n] != 0)
	{
		n++;
	}
	while (suffix[k] != 0)
	{
		k++;
	}
	if (k == 0 || k > n)
	{
		return false;
	}
	for (int i = 0; i < k; i++)
	{
		if (s[n - k + i] != suffix[i])
		{
			return false;
		}
	}
	s[n - k] = 0;
	return true;
}

enum MenuSide
{
	MenuSide_None,
	MenuSide_Page,   // " »"
	MenuSide_State   // " [text]": price or toggle state
};

// A numbered menu row: the label, then what the row shows on the right.
stock void MenuRow(const char[] label, MenuSide side, const char[] text, char[] out, int maxlen)
{
	int n = StrAppend(out, 0, maxlen, label);
	switch (side)
	{
		case MenuSide_Page:
		{
			StrAppend(out, n, maxlen, " »");
		}
		case MenuSide_State:
		{
			n = StrAppend(out, n, maxlen, " [");
			n = StrAppend(out, n, maxlen, text);
			StrAppend(out, n, maxlen, "]");
		}
	}
}

static const char REASON_SEP[] = " · ";

// Why the page's disabled items are locked, as one line under the menu title: each reason once.
stock void AddReason(char[] line, int maxlen, const char[] reason)
{
	if (reason[0] == 0 || HasReason(line, reason))
	{
		return;
	}
	int n = 0;
	while (line[n] != 0)
	{
		n++;
	}
	if (n > 0)
	{
		n = StrAppend(line, n, maxlen, REASON_SEP);
	}
	StrAppend(line, n, maxlen, reason);
}

stock bool HasReason(const char[] line, const char[] reason)
{
	int i = 0;
	while (line[i] != 0)
	{
		int j = 0;
		while (reason[j] != 0 && line[i + j] == reason[j])
		{
			j++;
		}
		if (reason[j] == 0 && (line[i + j] == 0 || AtReasonSep(line, i + j)))
		{
			return true;
		}
		while (line[i] != 0 && !AtReasonSep(line, i))
		{
			i++;
		}
		if (line[i] != 0)
		{
			i += sizeof(REASON_SEP) - 1;
		}
	}
	return false;
}

static stock bool AtReasonSep(const char[] line, int at)
{
	for (int k = 0; REASON_SEP[k] != 0; k++)
	{
		if (line[at + k] != REASON_SEP[k])
		{
			return false;
		}
	}
	return true;
}
