// Pure SourcePawn helpers: no SourceMod natives, so tests/demos_pure_test.sp runs them in the bare
// SourcePawn VM (spshell). Chunking and retries mirror the CS2 plugin (Flute-CMS/cs2-demos, demos.cpp); the
// signing crypto comes from connect's flute/pure.sp, included before this file.

#define DEMOS_CHUNK_SIZE 2097152     // 2 MiB, backends write chunk n at offset n * 2 MiB
#define DEMOS_MAX_RETRIES 5
#define DEMOS_RETRY_PARK_SEC 120
#define DEMOS_QUEUE_WARN 5
#define DEMOS_QUEUE_HARD_CAP 64
#define DEMOS_API "/api/v1/demos/upload"

enum DemosStage
{
	Stage_Init = 0,
	Stage_Chunk,
	Stage_Complete,
	Stage_Done
};

static const int DEMOS_BACKOFF[DEMOS_MAX_RETRIES] = { 2, 5, 15, 30, 60 };

// A transient failure (network error, timeout, 5xx) of the current step. Returns the delay before the step
// runs again. After DEMOS_MAX_RETRIES the job parks for DEMOS_RETRY_PARK_SEC and the retry counter resets;
// a parked Complete restarts the whole upload from Init/chunk 0 (flute-cs2 docs/demos/reference.md: "restarts from init").
int Demos_OnTransientFailure(DemosStage &stage, int &chunk, int &retries)
{
	if (retries >= DEMOS_MAX_RETRIES)
	{
		retries = 0;
		if (stage == Stage_Complete)
		{
			stage = Stage_Init;
			chunk = 0;
		}
		return DEMOS_RETRY_PARK_SEC;
	}
	return DEMOS_BACKOFF[retries++];
}

// status 0 = no HTTP response at all (connect error, timeout). Network errors, 429 and 5xx are transient.
bool Demos_IsTransientStatus(int status)
{
	return status <= 0 || status == 429 || status >= 500;
}

bool Demos_IsSuccessStatus(int status)
{
	return status >= 200 && status < 300;
}

int Demos_ChunkCount(int totalSize)
{
	return totalSize <= 0 ? 0 : (totalSize - 1) / DEMOS_CHUNK_SIZE + 1;
}

// Bytes in chunk `index` (0 past the end).
int Demos_ChunkLength(int totalSize, int index)
{
	int left = totalSize - index * DEMOS_CHUNK_SIZE;
	if (left <= 0)
	{
		return 0;
	}
	return left < DEMOS_CHUNK_SIZE ? left : DEMOS_CHUNK_SIZE;
}

int Demos_StrLen(const char[] s)
{
	int n = 0;
	while (s[n] != 0)
	{
		n++;
	}
	return n;
}

// Non-negative int → decimal. Returns the length.
int Demos_IntToStr(int value, char[] out, int maxlen, int minDigits = 1)
{
	char tmp[12];
	int n = 0;
	do
	{
		tmp[n++] = '0' + value % 10;
		value /= 10;
	}
	while (value > 0 && n < sizeof(tmp));
	while (n < minDigits && n < sizeof(tmp))
	{
		tmp[n++] = '0';
	}
	int len = 0;
	while (n > 0 && len < maxlen - 1)
	{
		out[len++] = tmp[--n];
	}
	out[len] = 0;
	return len;
}

// demo_uuid = unix_time * 1e6 + counter (cs2-demos GenerateUUID), as decimal text: it does not fit a cell.
void Demos_FormatUuid(int unixTime, int counter, char[] out, int maxlen)
{
	int len = Demos_IntToStr(unixTime, out, maxlen);
	Demos_IntToStr(counter % 1000000, out[len], maxlen - len, 6);
}

// "<digits><ext>" → uuid = digits. Anything else (other names, *.json.tmp, ...) → false.
bool Demos_ParseUuidFile(const char[] name, const char[] ext, char[] uuid, int maxlen)
{
	int len = Demos_StrLen(name), extLen = Demos_StrLen(ext);
	int digits = len - extLen;
	if (digits < 1 || digits >= maxlen)
	{
		return false;
	}
	for (int i = 0; i < extLen; i++)
	{
		if (name[digits + i] != ext[i])
		{
			return false;
		}
	}
	for (int i = 0; i < digits; i++)
	{
		if (name[i] < '0' || name[i] > '9')
		{
			return false;
		}
		uuid[i] = name[i];
	}
	uuid[digits] = 0;
	return true;
}

static int Demos_Utf8Length(int c)
{
	if (c < 0x80) return 1;
	if (c >= 0xC2 && c <= 0xDF) return 2;
	if (c >= 0xE0 && c <= 0xEF) return 3;
	if (c >= 0xF0 && c <= 0xF4) return 4;
	return 0;
}

// Valid UTF-8 sequence of `need` bytes at input[i]? Rejects overlongs, surrogates and > U+10FFFF.
static bool Demos_Utf8Valid(const char[] input, int i, int need)
{
	int c0 = input[i] & 0xFF;
	for (int k = 1; k < need; k++)
	{
		if ((input[i + k] & 0xC0) != 0x80)
		{
			return false;
		}
	}
	int c1 = input[i + 1] & 0xFF;
	if (need == 3)
	{
		if (c0 == 0xE0 && c1 < 0xA0) return false;   // overlong
		if (c0 == 0xED && c1 >= 0xA0) return false;  // UTF-16 surrogate
	}
	else if (need == 4)
	{
		if (c0 == 0xF0 && c1 < 0x90) return false;   // overlong
		if (c0 == 0xF4 && c1 >= 0x90) return false;  // > U+10FFFF
	}
	return true;
}

// JSON string body (without quotes). Invalid UTF-8 bytes are dropped (cs2-demos SanitizeUtf8), control
// characters become \u00XX, and the output never ends inside a multi-byte character. Returns the length.
int Demos_JsonEscape(const char[] input, char[] output, int maxlen)
{
	static const char hex[] = "0123456789abcdef";
	int pos = 0;
	int i = 0;
	while (input[i] != 0)
	{
		int c = input[i] & 0xFF;
		int need = Demos_Utf8Length(c);
		if (need == 0 || (need > 1 && !Demos_Utf8Valid(input, i, need)))
		{
			i++;
			continue;
		}
		if (need > 1)
		{
			if (pos + need > maxlen - 1)
			{
				break;
			}
			for (int k = 0; k < need; k++)
			{
				output[pos++] = input[i + k];
			}
			i += need;
			continue;
		}
		if (c == '"' || c == '\\')
		{
			if (pos + 2 > maxlen - 1) break;
			output[pos++] = '\\';
			output[pos++] = c;
		}
		else if (c < 0x20)
		{
			if (pos + 6 > maxlen - 1) break;
			output[pos++] = '\\';
			output[pos++] = 'u';
			output[pos++] = '0';
			output[pos++] = '0';
			output[pos++] = hex[c >> 4];
			output[pos++] = hex[c & 0x0F];
		}
		else
		{
			if (pos + 1 > maxlen - 1) break;
			output[pos++] = c;
		}
		i++;
	}
	output[pos] = 0;
	return pos;
}

static bool Demos_IsSpace(int c)
{
	return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

// Does the metadata list at least one voice participant (= a real player was on the server during the
// recording)? The same rule cs2-demos uses to drop idle-server recordings. Unparseable input → true
// (never throw away a demo we cannot judge).
bool Demos_JsonHasParticipants(const char[] json)
{
	static const char key[] = "\"participants\"";
	int keyLen = sizeof(key) - 1;
	for (int i = 0; json[i] != 0; i++)
	{
		int k = 0;
		while (k < keyLen && json[i + k] == key[k])
		{
			k++;
		}
		if (k < keyLen)
		{
			continue;
		}
		int p = i + keyLen;
		while (Demos_IsSpace(json[p])) p++;
		if (json[p] != ':') return true;
		p++;
		while (Demos_IsSpace(json[p])) p++;
		if (json[p] != '[') return true;
		p++;
		while (Demos_IsSpace(json[p])) p++;
		return json[p] != ']' && json[p] != 0;
	}
	return true;
}

static int g_DemosCrcTable[256];
static bool g_DemosCrcReady;

// Feeds bytes (one per cell) into a running IEEE CRC-32; start from 0, the last result is the file's crc32.
int Demos_Crc32(int crc, const int[] bytes, int count)
{
	if (!g_DemosCrcReady)
	{
		for (int n = 0; n < 256; n++)
		{
			int c = n;
			for (int k = 0; k < 8; k++)
			{
				c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
			}
			g_DemosCrcTable[n] = c;
		}
		g_DemosCrcReady = true;
	}
	crc = ~crc;
	for (int i = 0; i < count; i++)
	{
		crc = g_DemosCrcTable[(crc ^ bytes[i]) & 0xFF] ^ (crc >>> 8);
	}
	return ~crc;
}

// Appends raw text at out[pos]. Returns the new length, -1 when it does not fit.
int Demos_Append(char[] out, int pos, int maxlen, const char[] s)
{
	if (pos < 0)
	{
		return -1;
	}
	for (int i = 0; s[i] != 0; i++)
	{
		if (pos >= maxlen - 1)
		{
			return -1;
		}
		out[pos++] = s[i];
	}
	out[pos] = 0;
	return pos;
}

// Appends "&name=value" ("name=value" at pos 0). Only the bytes form decoding gives a meaning to (% & + =, space,
// control characters) are percent-encoded, so the metadata JSON keeps about its size. Returns the new length, -1
// when it does not fit.
int Demos_FormField(char[] out, int pos, int maxlen, const char[] name, const char[] value)
{
	static const char hex[] = "0123456789ABCDEF";
	pos = Demos_Append(out, pos, maxlen, pos > 0 ? "&" : "");
	pos = Demos_Append(out, pos, maxlen, name);
	pos = Demos_Append(out, pos, maxlen, "=");
	if (pos < 0)
	{
		return -1;
	}
	for (int i = 0; value[i] != 0; i++)
	{
		int c = value[i] & 0xFF;
		bool plain = c > ' ' && c != 0x7F && c != '%' && c != '&' && c != '+' && c != '=';
		if (pos + (plain ? 1 : 3) > maxlen - 1)
		{
			return -1;
		}
		if (plain)
		{
			out[pos++] = c;
		}
		else
		{
			out[pos++] = '%';
			out[pos++] = hex[c >> 4];
			out[pos++] = hex[c & 0x0F];
		}
	}
	out[pos] = 0;
	return pos;
}

// Path part of a site URL ("" for https://example.com, "/forum" for https://example.com/forum).
void Demos_UrlPath(const char[] url, char[] out, int maxlen)
{
	out[0] = 0;
	int i = 0;
	while (url[i] != 0 && !(url[i] == ':' && url[i + 1] == '/' && url[i + 2] == '/'))
	{
		i++;
	}
	if (url[i] == 0)
	{
		return;
	}
	i += 3;
	while (url[i] != 0 && url[i] != '/')
	{
		i++;
	}
	Demos_Append(out, 0, maxlen, url[i]);
}

static int Demos_SkipSpace(const char[] s, int p)
{
	while (Demos_IsSpace(s[p]))
	{
		p++;
	}
	return p;
}

static int Demos_HexDigit(int c)
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

static int Demos_Hex4(const char[] s, int p)
{
	int v = 0;
	for (int k = 0; k < 4; k++)
	{
		int h = Demos_HexDigit(s[p + k]);
		if (h < 0)
		{
			return -1;
		}
		v = v * 16 + h;
	}
	return v;
}

static int Demos_PutUtf8(char[] out, int n, int maxlen, int cp)
{
	int need = cp < 0x80 ? 1 : (cp < 0x800 ? 2 : (cp < 0x10000 ? 3 : 4));
	if (n + need > maxlen - 1)
	{
		return -1;
	}
	switch (need)
	{
		case 1: out[n++] = cp;
		case 2:
		{
			out[n++] = 0xC0 | (cp >> 6);
			out[n++] = 0x80 | (cp & 0x3F);
		}
		case 3:
		{
			out[n++] = 0xE0 | (cp >> 12);
			out[n++] = 0x80 | ((cp >> 6) & 0x3F);
			out[n++] = 0x80 | (cp & 0x3F);
		}
		case 4:
		{
			out[n++] = 0xF0 | (cp >> 18);
			out[n++] = 0x80 | ((cp >> 12) & 0x3F);
			out[n++] = 0x80 | ((cp >> 6) & 0x3F);
			out[n++] = 0x80 | (cp & 0x3F);
		}
	}
	return n;
}

// A JSON string starting at s[p] (the opening quote), unescaped into out. Returns the position after the closing
// quote, -1 for anything malformed, too long, or holding \u0000 (it would end the string early).
int Demos_ReadJsonString(const char[] s, int p, char[] out, int maxlen)
{
	if (s[p] != '"')
	{
		return -1;
	}
	p++;
	int n = 0;
	for (;;)
	{
		int c = s[p] & 0xFF;
		if (c == '"')
		{
			out[n] = 0;
			return p + 1;
		}
		if (c < 0x20)
		{
			return -1;
		}
		if (c != '\\')
		{
			if (n >= maxlen - 1)
			{
				return -1;
			}
			out[n++] = c;
			p++;
			continue;
		}
		int e = s[p + 1];
		p += 2;
		int plain = -1;
		switch (e)
		{
			case '"': plain = '"';
			case '\\': plain = '\\';
			case '/': plain = '/';
			case 'b': plain = 0x08;
			case 'f': plain = 0x0C;
			case 'n': plain = 0x0A;
			case 'r': plain = 0x0D;
			case 't': plain = 0x09;
		}
		int cp = plain;
		if (e == 'u')
		{
			cp = Demos_Hex4(s, p);
			p += 4;
			if (cp >= 0xD800 && cp <= 0xDBFF)
			{
				int low = s[p] == '\\' && s[p + 1] == 'u' ? Demos_Hex4(s, p + 2) : -1;
				if (low < 0xDC00 || low > 0xDFFF)
				{
					return -1;
				}
				cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
				p += 6;
			}
			else if (cp >= 0xDC00 && cp <= 0xDFFF)
			{
				return -1;
			}
		}
		if (cp <= 0)
		{
			return -1;
		}
		n = Demos_PutUtf8(out, n, maxlen, cp);
		if (n < 0)
		{
			return -1;
		}
	}
}

// The site's signed answer, {"signed": "<body>", "signature": "sha256=…"} in any order: both values unescaped.
bool Demos_ReadSignedAnswer(const char[] body, char[] signed, int signedLen, char[] signature, int signatureLen)
{
	int p = Demos_SkipSpace(body, 0);
	if (body[p] != '{')
	{
		return false;
	}
	bool haveSigned, haveSignature;
	char key[16];
	p++;
	for (;;)
	{
		p = Demos_ReadJsonString(body, Demos_SkipSpace(body, p), key, sizeof(key));
		if (p < 0)
		{
			return false;
		}
		p = Demos_SkipSpace(body, p);
		if (body[p] != ':')
		{
			return false;
		}
		p = Demos_SkipSpace(body, p + 1);
		if (SameString(key, "signed") && !haveSigned)
		{
			p = Demos_ReadJsonString(body, p, signed, signedLen);
			haveSigned = true;
		}
		else if (SameString(key, "signature") && !haveSignature)
		{
			p = Demos_ReadJsonString(body, p, signature, signatureLen);
			haveSignature = true;
		}
		else
		{
			return false;
		}
		if (p < 0)
		{
			return false;
		}
		p = Demos_SkipSpace(body, p);
		if (body[p] == ',')
		{
			p++;
			continue;
		}
		return body[p] == '}' && body[Demos_SkipSpace(body, p + 1)] == 0 && haveSigned && haveSignature;
	}
}

// Is the site's inner answer {"ok": true}?
bool Demos_JsonIsOk(const char[] json)
{
	static const char key[] = "\"ok\"";
	for (int i = 0; json[i] != 0; i++)
	{
		int k = 0;
		while (k < sizeof(key) - 1 && json[i + k] == key[k])
		{
			k++;
		}
		if (k < sizeof(key) - 1)
		{
			continue;
		}
		int p = Demos_SkipSpace(json, i + k);
		if (json[p] != ':')
		{
			return false;
		}
		p = Demos_SkipSpace(json, p + 1);
		return json[p] == 't' && json[p + 1] == 'r' && json[p + 2] == 'u' && json[p + 3] == 'e';
	}
	return false;
}
