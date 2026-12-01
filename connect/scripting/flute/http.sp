// Transport: RIPExt HTTPRequest. Every request names the server by its key id and is signed, every answer must be
// signed by the site (PROTOCOL.md §1).
//
// The signature covers the exact body bytes. RIPExt serialises a POST body with json_dumps(data, 0) — the
// same call JSONObject.ToString(buf, len, 0) makes — so hashing ToString's output hashes what goes on the wire.



// Returns false when nothing was sent (the callback will not run).
// path = "/sync", "/menu?identity=…" (already URL-encoded). body = null for GET.
bool Api(const char[] method, const char[] path, JSONObject body, HTTPRequestCallback callback, any value = 0)
{
	if (!Config_IsReady())
	{
		return false;
	}
	char base[256], token[128], url[1024];
	g_cvUrl.GetString(base, sizeof(base));
	g_cvToken.GetString(token, sizeof(token));
	TrimString(base);
	int len = strlen(base);
	while (len > 0 && base[len - 1] == '/')
	{
		base[--len] = 0;
	}
	FormatEx(url, sizeof(url), "%s%s%s", base, FLUTE_API, path);

	static char raw[BODY_MAX]; // static: a 64 KB local does not fit the plugin heap
	raw[0] = 0;
	if (body != null && !body.ToString(raw, sizeof(raw), 0))
	{
		LogError("request body over %d bytes, cannot sign it — not sent", BODY_MAX);
		return false;
	}

	// RIPExt checks the certificate, but follows redirects and takes http://: the token never goes on the wire. The
	// key id names the server without revealing the token or the key requests and answers are signed with.
	HTTPRequest req = new HTTPRequest(url);
	char keyId[33];
	KeyId(token, keyId);
	req.SetHeader("X-Flute-Key", "%s", keyId);
	req.SetHeader("Accept", "application/json");
	req.SetHeader("User-Agent", "%s", FLUTE_PLUGIN);
	req.Timeout = g_cvTimeout.IntValue;
	req.ConnectTimeout = g_cvTimeout.IntValue;

	// Fresh per request and signed with it: an answer recorded earlier cannot be replayed for this one.
	char nonce[33];
	FormatEx(nonce, sizeof(nonce), "%08x%08x%08x%08x", GetURandomInt(), GetURandomInt(), GetTime(), ++g_NonceSeq);
	req.SetHeader("X-Flute-Nonce", "%s", nonce);

	char target[512];
	UrlPath(base, target, sizeof(target));
	Format(target, sizeof(target), "%s%s%s", target, FLUTE_API, path);
	char key[65], bodyHash[65], ts[24], signature[65];
	Sha256Hex(token, key);
	Sha256Hex(raw, bodyHash);
	NextTimestamp(ts, sizeof(ts));
	int msgLen = strlen(target) + 192;
	char[] message = new char[msgLen];
	RequestMessage(ts, method, target, bodyHash, nonce, message, msgLen);
	HmacSha256Hex(key, message, signature);
	req.SetHeader("X-Flute-Timestamp", "%s", ts);
	req.SetHeader("X-Flute-Signature", "sha256=%s", signature);

	DataPack pack = new DataPack();
	pack.WriteFunction(callback);
	pack.WriteCell(value);
	pack.WriteString(nonce);

	DebugLog("%s %s", method, path);
	if (body == null)
	{
		req.Get(OnApiAnswer, pack);
	}
	else
	{
		req.Post(body, OnApiAnswer, pack);
	}
	return true;
}

// Hands the answer to the caller's callback together with the nonce its request carried.
public void OnApiAnswer(HTTPResponse response, DataPack pack, const char[] error)
{
	pack.Reset();
	Function callback = pack.ReadFunction();
	any value = pack.ReadCell();
	pack.ReadString(g_AnswerNonce, sizeof(g_AnswerNonce));
	delete pack;

	Call_StartFunction(null, callback);
	Call_PushCell(response);
	Call_PushCell(value);
	Call_PushString(error);
	Call_Finish();
	g_AnswerNonce[0] = 0;
}

// The usual body out of a signed answer once its signature checks out (caller deletes), null otherwise.
JSONObject OpenSignedAnswer(JSONObject outer, int status)
{
	static char body[BODY_MAX];
	char given[80], want[72], token[128], key[65];
	if (outer == null || !outer.HasKey("signed") || !outer.HasKey("signature")
		|| !outer.GetString("signed", body, sizeof(body)) || !outer.GetString("signature", given, sizeof(given)))
	{
		return null;
	}
	g_cvToken.GetString(token, sizeof(token));
	Sha256Hex(token, key);
	AnswerSignature(key, g_AnswerNonce, status, body, want);
	if (!SameString(given, want))
	{
		if (strlen(body) >= sizeof(body) - 1)
		{
			LogError("signed answer over %d bytes, cannot verify it", BODY_MAX);
		}
		return null;
	}
	return JSONObject.FromString(body);
}

// Path part of the site URL ("" for https://example.com, "/forum" for https://example.com/forum).
void UrlPath(const char[] url, char[] path, int maxlen)
{
	path[0] = 0;
	int scheme = StrContains(url, "://");
	int slash = scheme == -1 ? -1 : FindCharInString(url[scheme + 3], '/');
	if (slash != -1)
	{
		strcopy(path, maxlen, url[scheme + 3 + slash]);
	}
}

// Unix time in milliseconds, strictly increasing per process. SourceMod has no wall-clock milliseconds, so the
// sub-second part comes from the engine clock; the ±60 s window makes that precision irrelevant.
void NextTimestamp(char[] out, int maxlen)
{
	int sec = GetTime();
	int ms = RoundToFloor(FloatFraction(GetEngineTime()) * 1000.0) % 1000;
	if (sec < g_TsLastSec || (sec == g_TsLastSec && ms <= g_TsLastMs))
	{
		sec = g_TsLastSec;
		ms = g_TsLastMs + 1;
		if (ms > 999)
		{
			sec++;
			ms = 0;
		}
	}
	g_TsLastSec = sec;
	g_TsLastMs = ms;
	FormatEx(out, maxlen, "%d%03d", sec, ms);
}

// "steam%3A7656…" — the compact identity for query strings.
void IdentityQuery(const char[] steam64, char[] out, int maxlen)
{
	FormatEx(out, maxlen, "steam%%3A%s", steam64);
}

JSONObject IdentityJson(const char[] steam64)
{
	JSONObject id = new JSONObject();
	id.SetString("type", "steam");
	id.SetString("value", steam64);
	return id;
}

// Unwraps the envelope. Returns the `data` object (caller deletes) or null; on error fills code/message.
// g_ApiStatus = the HTTP status, 0 for a network error or an answer that is not the site's.
JSONObject ApiResult(HTTPResponse response, const char[] error, char[] code, int codeLen, char[] message = "", int messageLen = 0)
{
	code[0] = 0;
	g_ApiStatus = 0;
	if (messageLen > 0)
	{
		message[0] = 0;
	}
	if (error[0] != 0)
	{
		strcopy(code, codeLen, "network_error");
		if (messageLen > 0)
		{
			strcopy(message, messageLen, error);
		}
		strcopy(g_LastError, sizeof(g_LastError), error);
		return null;
	}

	// RIPExt's response.Data throws on a non-JSON body (proxy error pages, "Bad Request" from a web server).
	int status = view_as<int>(response.Status);
	char type[64];
	JSONObject root = null;
	if (response.GetHeader("Content-Type", type, sizeof(type)) && StrContains(type, "json", false) != -1)
	{
		root = view_as<JSONObject>(response.Data);
	}

	root = OpenSignedAnswer(root, status);
	if (root == null)
	{
		// Whoever wrote this could not prove they are the site: a network failure, nothing in it is read.
		// A bare 401 is how the site answers a key id it does not know — it has no key to sign with. A man in the
		// middle can answer the same: only reported, never acted on.
		bool rejected = status == 401;
		strcopy(code, codeLen, rejected ? "unauthorized" : "network_error");
		strcopy(g_LastError, sizeof(g_LastError), rejected
			? "HTTP 401: the site refused the key id — reset the token in the admin and sm_flute_setup again"
			: "the answer is not signed by the site");
		g_ApiStatus = rejected ? 401 : 0;
		return null;
	}
	g_ApiStatus = status;

	if (status >= 200 && status < 300 && root != null && root.HasKey("data") && !root.IsNull("data"))
	{
		JSONObject data = view_as<JSONObject>(root.Get("data"));
		delete root;
		return data;
	}

	if (root != null && root.HasKey("errors"))
	{
		JSONArray errors = view_as<JSONArray>(root.Get("errors"));
		if (errors.Length > 0)
		{
			JSONObject first = view_as<JSONObject>(errors.Get(0));
			first.GetString("code", code, codeLen);
			if (messageLen > 0 && first.HasKey("message"))
			{
				first.GetString("message", message, messageLen);
			}
			delete first;
		}
		delete errors;
	}
	delete root;
	if (code[0] == 0)
	{
		FormatEx(code, codeLen, "http_%d", status);
	}
	FormatEx(g_LastError, sizeof(g_LastError), "HTTP %d %s", status, code);
	return null;
}
