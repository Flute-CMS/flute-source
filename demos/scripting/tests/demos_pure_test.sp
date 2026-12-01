// Runs in the bare SourcePawn VM (spshell from alliedmodders/sourcepawn), not on a game server:
//   spcomp tests/demos_pure_test.sp -i. -i../../connect/scripting -o demos_pure_test.smx && spshell demos_pure_test.smx
// Prints "ALL PASS" or the failing cases; grep the output (tools/run-pure-tests.sh does).
#pragma semicolon 1
#pragma newdecls required

native void print(const char[] s);
native void printnum(int n);

#include "flute/pure.sp"
#include "demos/pure.sp"

int g_failed;

bool StrEq(const char[] a, const char[] b)
{
	int i = 0;
	for (; a[i] != 0 && b[i] != 0; i++)
	{
		if (a[i] != b[i])
		{
			return false;
		}
	}
	return a[i] == b[i];
}

void CheckStr(const char[] name, const char[] got, const char[] want)
{
	if (!StrEq(got, want))
	{
		g_failed++;
		print("FAIL "); print(name); print("\n  got  "); print(got); print("\n  want "); print(want); print("\n");
	}
}

void CheckInt(const char[] name, int got, int want)
{
	if (got != want)
	{
		g_failed++;
		print("FAIL "); print(name); print(" got "); printnum(got); print(" want "); printnum(want);
	}
}

void TestChunks()
{
	CheckInt("chunks 0 bytes", Demos_ChunkCount(0), 0);
	CheckInt("chunks 1 byte", Demos_ChunkCount(1), 1);
	CheckInt("chunks exactly 2 MiB", Demos_ChunkCount(DEMOS_CHUNK_SIZE), 1);
	CheckInt("chunks 2 MiB + 1", Demos_ChunkCount(DEMOS_CHUNK_SIZE + 1), 2);
	CheckInt("chunks 80 MiB", Demos_ChunkCount(80 * 1024 * 1024), 40);
	CheckInt("chunk len first", Demos_ChunkLength(DEMOS_CHUNK_SIZE + 10, 0), DEMOS_CHUNK_SIZE);
	CheckInt("chunk len tail", Demos_ChunkLength(DEMOS_CHUNK_SIZE + 10, 1), 10);
	CheckInt("chunk len past end", Demos_ChunkLength(DEMOS_CHUNK_SIZE + 10, 2), 0);
	CheckInt("chunk len exact tail", Demos_ChunkLength(2 * DEMOS_CHUNK_SIZE, 1), DEMOS_CHUNK_SIZE);
}

void TestRetrySchedule()
{
	DemosStage stage = Stage_Chunk;
	int chunk = 7, retries = 0;
	static const int want[] = { 2, 5, 15, 30, 60, 120, 2, 5 };
	for (int i = 0; i < sizeof(want); i++)
	{
		CheckInt("backoff step", Demos_OnTransientFailure(stage, chunk, retries), want[i]);
	}
	CheckInt("chunk stage keeps its chunk after park", chunk, 7);
	CheckInt("chunk stage stays chunk", view_as<int>(stage), view_as<int>(Stage_Chunk));
	CheckInt("retries after park + 2", retries, 2);

	stage = Stage_Complete;
	chunk = 40;
	retries = 0;
	for (int i = 0; i < DEMOS_MAX_RETRIES; i++)
	{
		Demos_OnTransientFailure(stage, chunk, retries);
	}
	CheckInt("complete still complete before park", view_as<int>(stage), view_as<int>(Stage_Complete));
	CheckInt("complete park delay", Demos_OnTransientFailure(stage, chunk, retries), DEMOS_RETRY_PARK_SEC);
	CheckInt("parked complete restarts from init", view_as<int>(stage), view_as<int>(Stage_Init));
	CheckInt("parked complete resets chunk", chunk, 0);
	CheckInt("parked complete resets retries", retries, 0);

	CheckInt("transient network", Demos_IsTransientStatus(0), 1);
	CheckInt("transient 500", Demos_IsTransientStatus(500), 1);
	CheckInt("transient 503", Demos_IsTransientStatus(503), 1);
	CheckInt("transient 429", Demos_IsTransientStatus(429), 1);
	CheckInt("terminal 401", Demos_IsTransientStatus(401), 0);
	CheckInt("terminal 404", Demos_IsTransientStatus(404), 0);
	CheckInt("success 200", Demos_IsSuccessStatus(200), 1);
	CheckInt("success 204", Demos_IsSuccessStatus(204), 1);
	CheckInt("not success 301", Demos_IsSuccessStatus(301), 0);
}

void TestJson()
{
	char out[256];
	Demos_JsonEscape("plain", out, sizeof(out));
	CheckStr("json plain", out, "plain");
	Demos_JsonEscape("say \"hi\" \\ bye", out, sizeof(out));
	CheckStr("json quotes/backslash", out, "say \\\"hi\\\" \\\\ bye");
	Demos_JsonEscape("a\nb\tc\x01", out, sizeof(out));
	CheckStr("json control chars", out, "a\\u000ab\\u0009c\\u0001");
	Demos_JsonEscape("Привет 👾 ez", out, sizeof(out));
	CheckStr("json utf8 passthrough", out, "Привет 👾 ez");

	// Invalid bytes: lone continuation, cp1251 "Ïðèâåò", truncated 3-byte sequence, overlong '/', surrogate.
	static const int badBytes[] = { 'a', 0x80, 'b', 0xCF, 0xF0, 'c', 0xE2, 0x82, 'd', 0xC0, 0xAF, 'e', 0xED, 0xA0, 0x80, 'f', 0 };
	char bad[sizeof(badBytes)];
	for (int i = 0; i < sizeof(badBytes); i++)
	{
		bad[i] = badBytes[i];
	}
	Demos_JsonEscape(bad, out, sizeof(out));
	CheckStr("json invalid utf8 stripped", out, "abcdef");

	// Never cut a multi-byte char: "яя" is 4 bytes; with room for 3 only one fits.
	char small[4];
	int n = Demos_JsonEscape("яя", small, sizeof(small));
	CheckInt("json cut len", n, 2);
	CheckStr("json cut value", small, "я");
	char tiny[3];
	Demos_JsonEscape("\"x", tiny, sizeof(tiny));
	CheckStr("json no half escape", tiny, "\\\"");
}

void TestRecovery()
{
	char uuid[24];
	CheckInt("parse dem", Demos_ParseUuidFile("1729012345000001.dem", ".dem", uuid, sizeof(uuid)), 1);
	CheckStr("parse dem uuid", uuid, "1729012345000001");
	CheckInt("parse json", Demos_ParseUuidFile("1729012345000001.json", ".json", uuid, sizeof(uuid)), 1);
	CheckInt("reject tmp", Demos_ParseUuidFile("1729012345000001.json.tmp", ".json", uuid, sizeof(uuid)), 0);
	CheckInt("reject name", Demos_ParseUuidFile("match.dem", ".dem", uuid, sizeof(uuid)), 0);
	CheckInt("reject bare ext", Demos_ParseUuidFile(".dem", ".dem", uuid, sizeof(uuid)), 0);
	CheckInt("reject rounds", Demos_ParseUuidFile("1729012345000001.rounds", ".dem", uuid, sizeof(uuid)), 0);

	Demos_FormatUuid(1729012345, 1, uuid, sizeof(uuid));
	CheckStr("uuid format", uuid, "1729012345000001");
	Demos_FormatUuid(1729012345, 1234567, uuid, sizeof(uuid));
	CheckStr("uuid counter wraps", uuid, "1729012345234567");

	CheckInt("participants present", Demos_JsonHasParticipants("{\"voice\":{\"participants\":[{\"steamid64\":\"1\"}]}}"), 1);
	CheckInt("participants empty", Demos_JsonHasParticipants("{\"voice\":{\"participants\":[]},\"rounds\":[]}"), 0);
	CheckInt("participants empty pretty", Demos_JsonHasParticipants("{\n  \"participants\" : [ \n ]\n}"), 0);
	CheckInt("participants missing = keep", Demos_JsonHasParticipants("{\"rounds\":[]}"), 1);
	CheckInt("participants garbage = keep", Demos_JsonHasParticipants("{\"participants\":"), 1);
}

void TestSigning()
{
	// byte i = i * 7: NULs included, fed in uneven pieces like the frame slices
	char buf[200];
	for (int i = 0; i < sizeof(buf); i++)
	{
		buf[i] = (i * 7) & 0xFF;
	}
	Sha256 ctx;
	ctx.Init();
	ctx.Chars(buf, 0, 13);
	ctx.Chars(buf, 13, 137);
	ctx.Chars(buf, 150, 50);
	int d[32];
	ctx.Final(d);
	char bodyHash[65];
	BytesToHex(d, 32, bodyHash);
	CheckStr("chunk hash with NULs", bodyHash, "b531abd8dae7232c861ac9f50aff9952d29c8d4c3772551cc5bce5d39d2cd08d");

	char key[65], message[512], signature[65], target[256];
	Sha256Hex("flute_srv_test", key);
	Demos_UrlPath("https://example.com/forum", target, sizeof(target));
	StrAppend(target, Demos_StrLen(target), sizeof(target), DEMOS_API);
	StrAppend(target, Demos_StrLen(target), sizeof(target), "?action=chunk&upload_id=1729012345000001&chunk=0");
	RequestMessage("1790000000000", "POST", target, bodyHash, "0123456789abcdef0123456789abcdef", message, sizeof(message));
	HmacSha256Hex(key, message, signature);
	CheckStr("chunk request signature", signature, "7402c54c64629478e6f56dc3f14648415b54e29dd86013558b1e7a94dc7c69a8");

	char answer[72];
	AnswerSignature(key, "0123456789abcdef0123456789abcdef", 200, "{\"ok\":true}", answer);
	CheckStr("answer signature", answer, "sha256=2e7a574f9a039bcec9e69d9a0a8d53041f4b19dcb3758b5f664cf7fa67655052");
}

void TestUrlPath()
{
	char path[64];
	Demos_UrlPath("https://example.com", path, sizeof(path));
	CheckStr("url path root", path, "");
	Demos_UrlPath("http://127.0.0.1:18090/forum", path, sizeof(path));
	CheckStr("url path sub", path, "/forum");
}

void TestForm()
{
	char body[128];
	int n = Demos_FormField(body, 0, sizeof(body), "upload_id", "1729012345000001");
	n = Demos_FormField(body, n, sizeof(body), "json_data", "{\"a\":\"x&y=z+1 %\"}\n\tq");
	CheckStr("form body", body, "upload_id=1729012345000001&json_data={\"a\":\"x%26y%3Dz%2B1%20%25\"}%0A%09q");
	CheckInt("form length", n, Demos_StrLen(body));
	char small[8];
	CheckInt("form overflow", Demos_FormField(small, 0, sizeof(small), "id", "12345"), -1);
}

void TestSignedAnswer()
{
	char inner[256], sig[80];
	CheckInt("php answer", Demos_ReadSignedAnswer("{\"signed\":\"{\\\"ok\\\":true}\",\"signature\":\"sha256=ab\"}", inner, sizeof(inner), sig, sizeof(sig)), 1);
	CheckStr("php inner", inner, "{\"ok\":true}");
	CheckStr("php signature", sig, "sha256=ab");
	CheckInt("inner ok", Demos_JsonIsOk(inner), 1);

	// json.dumps: \uXXXX for every non-ASCII character, a surrogate pair for the emoji, keys the other way round
	CheckInt("escaped answer", Demos_ReadSignedAnswer(" { \"signature\" : \"sha256=1\" , \"signed\": \"{\\\"errors\\\":[{\\\"message\\\":\\\"\\u041d\\u0435\\u0442 \\/ \\ud83d\\udc7e\\\"}]}\" } ", inner, sizeof(inner), sig, sizeof(sig)), 1);
	CheckStr("escaped inner", inner, "{\"errors\":[{\"message\":\"Нет / 👾\"}]}");
	CheckInt("error not ok", Demos_JsonIsOk(inner), 0);
	CheckInt("ok false", Demos_JsonIsOk("{\"ok\": false}"), 0);

	CheckInt("no signature", Demos_ReadSignedAnswer("{\"signed\":\"x\"}", inner, sizeof(inner), sig, sizeof(sig)), 0);
	CheckInt("extra key", Demos_ReadSignedAnswer("{\"signed\":\"x\",\"signature\":\"y\",\"ok\":true}", inner, sizeof(inner), sig, sizeof(sig)), 0);
	CheckInt("twice signed", Demos_ReadSignedAnswer("{\"signed\":\"x\",\"signed\":\"y\",\"signature\":\"y\"}", inner, sizeof(inner), sig, sizeof(sig)), 0);
	CheckInt("trailing garbage", Demos_ReadSignedAnswer("{\"signed\":\"x\",\"signature\":\"y\"}x", inner, sizeof(inner), sig, sizeof(sig)), 0);
	CheckInt("NUL escape", Demos_ReadSignedAnswer("{\"signed\":\"x\\u0000y\",\"signature\":\"y\"}", inner, sizeof(inner), sig, sizeof(sig)), 0);
	CheckInt("lone surrogate", Demos_ReadSignedAnswer("{\"signed\":\"\\udc7e\",\"signature\":\"y\"}", inner, sizeof(inner), sig, sizeof(sig)), 0);
	CheckInt("not an object", Demos_ReadSignedAnswer("<html>502</html>", inner, sizeof(inner), sig, sizeof(sig)), 0);
	char tiny[4];
	CheckInt("inner too long", Demos_ReadSignedAnswer("{\"signed\":\"abcdef\",\"signature\":\"y\"}", tiny, sizeof(tiny), sig, sizeof(sig)), 0);
}

public int main()
{
	TestChunks();
	TestRetrySchedule();
	TestJson();
	TestRecovery();
	TestSigning();
	TestUrlPath();
	TestForm();
	TestSignedAnswer();
	int digits[9] = {'1', '2', '3', '4', '5', '6', '7', '8', '9'};
	CheckInt("crc32 of 123456789", Demos_Crc32(0, digits, 9), 0xCBF43926);
	int tail[5] = {'5', '6', '7', '8', '9'};
	CheckInt("crc32 fed in two pieces", Demos_Crc32(Demos_Crc32(0, digits, 4), tail, 5), 0xCBF43926);

	if (g_failed == 0)
	{
		print("ALL PASS\n");
	}
	return g_failed;
}
