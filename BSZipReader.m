#import <Foundation/Foundation.h>
#include "BSZipReader.h"

// --- C ÇEKİRDEK BAŞLANGIÇ ---
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>
#include <zlib.h>

struct BSZipArchive {
	FILE *file;
	uint64_t fileSize;
	BSZipEntry *entries;
	size_t count;
};

static uint16_t bsz_le16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t bsz_le32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
static uint64_t bsz_le64(const uint8_t *p) { return (uint64_t)bsz_le32(p) | ((uint64_t)bsz_le32(p + 4) << 32); }

size_t BSZipReadRaw(BSZipArchive *zip, uint64_t offset, void *buffer, size_t length)
{
	if (!zip || offset >= zip->fileSize) return 0;
	if (fseeko(zip->file, (off_t)offset, SEEK_SET) != 0) return 0;
	return fread(buffer, 1, length, zip->file);
}

#pragma mark zlib (çalışma anında yüklenir)

typedef int (*bsz_inflateInit2_t)(z_streamp, int, const char *, int);
typedef int (*bsz_inflate_t)(z_streamp, int);
typedef int (*bsz_inflateEnd_t)(z_streamp);
static bsz_inflateInit2_t bsz_inflateInit2;
static bsz_inflate_t bsz_inflate;
static bsz_inflateEnd_t bsz_inflateEnd;

static int bsz_load_zlib(void)
{
	if (bsz_inflate) return 1;
	const char *paths[] = { "/usr/lib/libz.1.dylib", "/usr/lib/libz.dylib", "libz.so.1", "libz.so" };
	void *h = NULL;
	for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]) && !h; i++) h = dlopen(paths[i], RTLD_NOW);
	if (!h) return 0;
	bsz_inflateInit2 = (bsz_inflateInit2_t)dlsym(h, "inflateInit2_");
	bsz_inflateEnd = (bsz_inflateEnd_t)dlsym(h, "inflateEnd");
	bsz_inflate = (bsz_inflate_t)dlsym(h, "inflate");
	return bsz_inflate && bsz_inflateInit2 && bsz_inflateEnd;
}

#pragma mark Açma

static void bsz_free_entries(BSZipArchive *zip)
{
	for (size_t i = 0; i < zip->count; i++) free(zip->entries[i].name);
	free(zip->entries);
	zip->entries = NULL;
	zip->count = 0;
}

BSZipArchive *BSZipOpen(const char *path)
{
	FILE *f = fopen(path, "rb");
	if (!f) return NULL;
	BSZipArchive *zip = calloc(1, sizeof(BSZipArchive));
	if (!zip) { fclose(f); return NULL; }
	zip->file = f;
	fseeko(f, 0, SEEK_END);
	zip->fileSize = (uint64_t)ftello(f);
	if (zip->fileSize < 22) goto fail;

	// Merkezi dizin sonunu (EOCD) dosyanın sonunda ara
	{
		uint64_t tailLen = zip->fileSize < 65557 ? zip->fileSize : 65557;
		uint64_t tailStart = zip->fileSize - tailLen;
		uint8_t *tail = malloc((size_t)tailLen);
		if (!tail) goto fail;
		if (BSZipReadRaw(zip, tailStart, tail, (size_t)tailLen) != tailLen) { free(tail); goto fail; }
		int64_t eocd = -1;
		for (int64_t i = (int64_t)tailLen - 22; i >= 0; i--) {
			if (bsz_le32(tail + i) == 0x06054b50u) { eocd = i; break; }
		}
		if (eocd < 0) { free(tail); goto fail; }
		uint64_t count = bsz_le16(tail + eocd + 10);
		uint64_t cdSize = bsz_le32(tail + eocd + 12);
		uint64_t cdOffset = bsz_le32(tail + eocd + 16);
		uint64_t eocdAbs = tailStart + (uint64_t)eocd;
		free(tail);

		// ZIP64 ise asıl değerler ZIP64 kaydında
		if ((count == 0xFFFF || cdSize == 0xFFFFFFFFu || cdOffset == 0xFFFFFFFFu) && eocdAbs >= 20) {
			uint8_t loc[20];
			if (BSZipReadRaw(zip, eocdAbs - 20, loc, 20) == 20 && bsz_le32(loc) == 0x07064b50u) {
				uint64_t z64 = bsz_le64(loc + 8);
				uint8_t rec[56];
				if (BSZipReadRaw(zip, z64, rec, 56) == 56 && bsz_le32(rec) == 0x06064b50u) {
					count = bsz_le64(rec + 32);
					cdSize = bsz_le64(rec + 40);
					cdOffset = bsz_le64(rec + 48);
				}
			}
		}
		if (cdOffset + cdSize > zip->fileSize || cdSize > 512ull * 1024 * 1024 || count > 4000000) goto fail;

		uint8_t *cd = malloc((size_t)cdSize + 1);
		if (!cd) goto fail;
		if (BSZipReadRaw(zip, cdOffset, cd, (size_t)cdSize) != cdSize) { free(cd); goto fail; }
		zip->entries = calloc((size_t)(count ? count : 1), sizeof(BSZipEntry));
		if (!zip->entries) { free(cd); goto fail; }

		uint64_t pos = 0;
		for (uint64_t i = 0; i < count && pos + 46 <= cdSize; i++) {
			const uint8_t *p = cd + pos;
			if (bsz_le32(p) != 0x02014b50u) break;
			uint16_t method = bsz_le16(p + 10);
			uint64_t comp = bsz_le32(p + 20);
			uint64_t size = bsz_le32(p + 24);
			uint16_t nameLen = bsz_le16(p + 28);
			uint16_t extraLen = bsz_le16(p + 30);
			uint16_t commentLen = bsz_le16(p + 32);
			uint64_t local = bsz_le32(p + 42);
			if (pos + 46 + nameLen + extraLen + commentLen > cdSize) break;

			// ZIP64 ek alanı: 0xFFFFFFFF olan değerler sırayla burada
			const uint8_t *extra = p + 46 + nameLen;
			uint16_t e = 0;
			while (e + 4 <= extraLen) {
				uint16_t tag = bsz_le16(extra + e);
				uint16_t len = bsz_le16(extra + e + 2);
				if (e + 4 + len > extraLen) break;
				if (tag == 0x0001) {
					const uint8_t *z = extra + e + 4;
					uint16_t used = 0;
					if (size == 0xFFFFFFFFu && used + 8 <= len) { size = bsz_le64(z + used); used += 8; }
					if (comp == 0xFFFFFFFFu && used + 8 <= len) { comp = bsz_le64(z + used); used += 8; }
					if (local == 0xFFFFFFFFu && used + 8 <= len) { local = bsz_le64(z + used); used += 8; }
				}
				e += 4 + len;
			}

			BSZipEntry *entry = &zip->entries[zip->count];
			entry->name = malloc(nameLen + 1);
			if (!entry->name) break;
			memcpy(entry->name, p + 46, nameLen);
			entry->name[nameLen] = 0;
			entry->method = method;
			entry->compressedSize = comp;
			entry->size = size;
			entry->localOffset = local;
			zip->count++;
			pos += 46 + nameLen + extraLen + commentLen;
		}
		free(cd);
	}
	return zip;

fail:
	BSZipClose(zip);
	return NULL;
}

void BSZipClose(BSZipArchive *zip)
{
	if (!zip) return;
	bsz_free_entries(zip);
	if (zip->file) fclose(zip->file);
	free(zip);
}

size_t BSZipCount(BSZipArchive *zip) { return zip ? zip->count : 0; }

const BSZipEntry *BSZipEntryAt(BSZipArchive *zip, size_t index)
{
	return (zip && index < zip->count) ? &zip->entries[index] : NULL;
}

const BSZipEntry *BSZipFind(BSZipArchive *zip, const char *name)
{
	if (!zip || !name) return NULL;
	for (size_t i = 0; i < zip->count; i++) if (strcmp(zip->entries[i].name, name) == 0) return &zip->entries[i];
	return NULL;
}

#pragma mark Okuma

// Yerel başlığı atlayıp verinin başladığı yeri bulur
static int64_t bsz_data_offset(BSZipArchive *zip, const BSZipEntry *entry)
{
	uint8_t h[30];
	if (BSZipReadRaw(zip, entry->localOffset, h, 30) != 30 || bsz_le32(h) != 0x04034b50u) return -1;
	uint64_t off = entry->localOffset + 30 + bsz_le16(h + 26) + bsz_le16(h + 28);
	if (off + entry->compressedSize > zip->fileSize) return -1;
	return (int64_t)off;
}

int64_t BSZipStoredDataOffset(BSZipArchive *zip, const BSZipEntry *entry)
{
	if (!zip || !entry || entry->method != 0) return -1;
	return bsz_data_offset(zip, entry);
}

int64_t BSZipRead(BSZipArchive *zip, const BSZipEntry *entry, uint64_t maxBytes, uint8_t **out)
{
	*out = NULL;
	if (!zip || !entry) return -1;
	int64_t dataOffset = bsz_data_offset(zip, entry);
	if (dataOffset < 0) return -1;
	uint64_t want = entry->size;
	if (maxBytes && want > maxBytes) want = maxBytes;
	if (want > 256ull * 1024 * 1024) return -1;   // bellek güvenliği
	uint8_t *buf = malloc((size_t)(want ? want : 1));
	if (!buf) return -1;

	if (entry->method == 0) {
		if (BSZipReadRaw(zip, (uint64_t)dataOffset, buf, (size_t)want) != want) { free(buf); return -1; }
		*out = buf;
		return (int64_t)want;
	}
	if (entry->method != 8 || !bsz_load_zlib()) { free(buf); return -1; }

	z_stream s;
	memset(&s, 0, sizeof(s));
	if (bsz_inflateInit2(&s, -MAX_WBITS, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) { free(buf); return -1; }
	uint8_t in[65536];
	uint64_t remaining = entry->compressedSize;
	uint64_t readPos = (uint64_t)dataOffset;
	uint64_t produced = 0;
	int status = Z_OK;
	while (produced < want && status != Z_STREAM_END) {
		if (s.avail_in == 0) {
			if (remaining == 0) break;
			size_t chunk = remaining < sizeof(in) ? (size_t)remaining : sizeof(in);
			if (BSZipReadRaw(zip, readPos, in, chunk) != chunk) break;
			readPos += chunk;
			remaining -= chunk;
			s.next_in = in;
			s.avail_in = (uInt)chunk;
		}
		uint64_t space = want - produced;
		s.next_out = buf + produced;
		s.avail_out = (uInt)(space > 0x40000000u ? 0x40000000u : space);
		uInt before = s.avail_out;
		status = bsz_inflate(&s, Z_NO_FLUSH);
		produced += before - s.avail_out;
		if (status != Z_OK && status != Z_STREAM_END) break;
	}
	bsz_inflateEnd(&s);
	if (produced < want) { free(buf); return -1; }
	*out = buf;
	return (int64_t)produced;
}

// Bellekteki ham deflate verisini açar (uzaktan okunan zip parçaları için). outSize: beklenen boyut.
int64_t BSZipInflateBuffer(const uint8_t *in, size_t inLen, uint64_t outSize, uint8_t **out)
{
	*out = NULL;
	if (outSize > 64ull * 1024 * 1024 || !bsz_load_zlib()) return -1;
	uint8_t *buf = malloc((size_t)(outSize ? outSize : 1));
	if (!buf) return -1;
	z_stream s;
	memset(&s, 0, sizeof(s));
	if (bsz_inflateInit2(&s, -MAX_WBITS, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) { free(buf); return -1; }
	s.next_in = (Bytef *)in;
	s.avail_in = (uInt)inLen;
	s.next_out = buf;
	s.avail_out = (uInt)outSize;
	int status = bsz_inflate(&s, Z_FINISH);
	uint64_t produced = outSize - s.avail_out;
	bsz_inflateEnd(&s);
	if ((status != Z_STREAM_END && status != Z_OK && status != Z_BUF_ERROR) || produced != outSize) { free(buf); return -1; }
	*out = buf;
	return (int64_t)produced;
}
// --- C ÇEKİRDEK BİTİŞ ---
