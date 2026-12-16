// Saf C (Objective-C dosyası olarak derlenir, Nyxian .m dosyalarını derlediği için).
#include "BSZipAppend.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/types.h>

static uint16_t za_le16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t za_le32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
static uint64_t za_le64(const uint8_t *p) { return (uint64_t)za_le32(p) | ((uint64_t)za_le32(p + 4) << 32); }

static void za_put16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void za_put32(uint8_t *p, uint32_t v) { for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> (8 * i)); }
static void za_put64(uint8_t *p, uint64_t v) { for (int i = 0; i < 8; i++) p[i] = (uint8_t)(v >> (8 * i)); }

static uint32_t za_crc32(const uint8_t *buf, uint64_t len)
{
	static uint32_t table[256];
	static int ready = 0;
	if (!ready) {
		for (uint32_t i = 0; i < 256; i++) {
			uint32_t c = i;
			for (int k = 0; k < 8; k++) c = (c & 1) ? 0xEDB88320u ^ (c >> 1) : c >> 1;
			table[i] = c;
		}
		ready = 1;
	}
	uint32_t crc = 0xFFFFFFFFu;
	for (uint64_t i = 0; i < len; i++) crc = table[(crc ^ buf[i]) & 0xFF] ^ (crc >> 8);
	return ~crc;
}

static void za_error(char *err, size_t errLen, const char *message)
{
	if (err && errLen) { strncpy(err, message, errLen - 1); err[errLen - 1] = 0; }
}

static int za_write(FILE *f, const void *data, size_t len)
{
	return len == 0 || fwrite(data, 1, len, f) == len ? 0 : -1;
}

int BSZipAppendFiles(const char *path, const BSZipNewFile *files, size_t count, char *err, size_t errLen)
{
	FILE *f = fopen(path, "r+b");
	if (!f) { za_error(err, errLen, "zip dosyası açılamadı"); return -1; }
	uint8_t *cd = NULL, *tail = NULL, *newCD = NULL;
	int result = -1;

	if (fseeko(f, 0, SEEK_END) != 0) { za_error(err, errLen, "dosya okunamadı"); goto done; }
	uint64_t fileSize = (uint64_t)ftello(f);
	if (fileSize < 22) { za_error(err, errLen, "zip dosyası çok kısa"); goto done; }

	// 1) Kapanış kaydını (EOCD) bul
	uint64_t tailLen = fileSize < 65557 ? fileSize : 65557;
	uint64_t tailStart = fileSize - tailLen;
	tail = malloc((size_t)tailLen);
	if (!tail || fseeko(f, (off_t)tailStart, SEEK_SET) != 0 || fread(tail, 1, (size_t)tailLen, f) != tailLen) {
		za_error(err, errLen, "zip sonu okunamadı"); goto done;
	}
	int64_t eocd = -1;
	for (int64_t i = (int64_t)tailLen - 22; i >= 0; i--) if (za_le32(tail + i) == 0x06054b50u) { eocd = i; break; }
	if (eocd < 0) { za_error(err, errLen, "zip kapanış kaydı yok"); goto done; }
	uint64_t entries = za_le16(tail + eocd + 10);
	uint64_t cdSize = za_le32(tail + eocd + 12);
	uint64_t cdOffset = za_le32(tail + eocd + 16);
	uint64_t eocdAbs = tailStart + (uint64_t)eocd;
	if ((entries == 0xFFFF || cdSize == 0xFFFFFFFFu || cdOffset == 0xFFFFFFFFu) && eocdAbs >= 20) {
		uint8_t loc[20], rec[56];
		if (fseeko(f, (off_t)(eocdAbs - 20), SEEK_SET) == 0 && fread(loc, 1, 20, f) == 20 && za_le32(loc) == 0x07064b50u) {
			uint64_t z64 = za_le64(loc + 8);
			if (fseeko(f, (off_t)z64, SEEK_SET) == 0 && fread(rec, 1, 56, f) == 56 && za_le32(rec) == 0x06064b50u) {
				entries = za_le64(rec + 32);
				cdSize = za_le64(rec + 40);
				cdOffset = za_le64(rec + 48);
			}
		}
	}
	if (cdOffset + cdSize > fileSize || cdSize > 512ull * 1024 * 1024) { za_error(err, errLen, "merkezi dizin bozuk"); goto done; }

	// 2) Eski merkezi dizini belleğe al
	cd = malloc((size_t)(cdSize ? cdSize : 1));
	if (!cd || fseeko(f, (off_t)cdOffset, SEEK_SET) != 0 || (cdSize && fread(cd, 1, (size_t)cdSize, f) != cdSize)) {
		za_error(err, errLen, "merkezi dizin okunamadı"); goto done;
	}

	// DOS tarih/saat
	time_t now = time(NULL);
	struct tm tmv;
	localtime_r(&now, &tmv);
	uint16_t dosTime = (uint16_t)((tmv.tm_hour << 11) | (tmv.tm_min << 5) | (tmv.tm_sec / 2));
	uint16_t dosDate = (uint16_t)(((tmv.tm_year - 80) << 9) | ((tmv.tm_mon + 1) << 5) | tmv.tm_mday);

	// 3) Yeni dosyaları eski merkezi dizinin yerine yaz
	size_t newCDCap = 0;
	for (size_t i = 0; i < count; i++) newCDCap += 46 + strlen(files[i].name) + 28;
	newCD = malloc(newCDCap ? newCDCap : 1);
	if (!newCD) { za_error(err, errLen, "bellek yetersiz"); goto done; }
	size_t newCDLen = 0;

	if (fseeko(f, (off_t)cdOffset, SEEK_SET) != 0) { za_error(err, errLen, "yazma konumu ayarlanamadı"); goto done; }
	for (size_t i = 0; i < count; i++) {
		const BSZipNewFile *nf = &files[i];
		uint64_t localOffset = (uint64_t)ftello(f);
		uint16_t nameLen = (uint16_t)strlen(nf->name);
		uint32_t crc = za_crc32(nf->data, nf->size);
		int bigSize = nf->size >= 0xFFFFFFFFull;
		int bigOffset = localOffset >= 0xFFFFFFFFull;

		// Yerel başlık (boyut 4 GB'ı geçerse ZIP64 ek alanı)
		uint8_t lh[30 + 20];
		memset(lh, 0, sizeof(lh));
		za_put32(lh, 0x04034b50u);
		za_put16(lh + 4, bigSize ? 45 : 20);
		za_put16(lh + 6, 0x0800);            // UTF-8 adlar
		za_put16(lh + 8, 0);                 // stored
		za_put16(lh + 10, dosTime);
		za_put16(lh + 12, dosDate);
		za_put32(lh + 14, crc);
		za_put32(lh + 18, bigSize ? 0xFFFFFFFFu : (uint32_t)nf->size);
		za_put32(lh + 22, bigSize ? 0xFFFFFFFFu : (uint32_t)nf->size);
		za_put16(lh + 26, nameLen);
		za_put16(lh + 28, bigSize ? 20 : 0);
		if (za_write(f, lh, 30) || za_write(f, nf->name, nameLen)) { za_error(err, errLen, "yazılamadı"); goto done; }
		if (bigSize) {
			uint8_t ex[20];
			za_put16(ex, 0x0001); za_put16(ex + 2, 16);
			za_put64(ex + 4, nf->size); za_put64(ex + 12, nf->size);
			if (za_write(f, ex, 20)) { za_error(err, errLen, "yazılamadı"); goto done; }
		}
		if (nf->size && za_write(f, nf->data, (size_t)nf->size)) { za_error(err, errLen, "veri yazılamadı"); goto done; }

		// Merkezi dizin kaydı
		uint8_t *c = newCD + newCDLen;
		uint16_t extraLen = (uint16_t)((bigSize ? 16 : 0) + (bigOffset ? 8 : 0));
		if (extraLen) extraLen += 4;
		memset(c, 0, 46);
		za_put32(c, 0x02014b50u);
		za_put16(c + 4, (3 << 8) | 45);       // Unix, 4.5
		za_put16(c + 6, (bigSize || bigOffset) ? 45 : 20);
		za_put16(c + 8, 0x0800);
		za_put16(c + 10, 0);
		za_put16(c + 12, dosTime);
		za_put16(c + 14, dosDate);
		za_put32(c + 16, crc);
		za_put32(c + 20, bigSize ? 0xFFFFFFFFu : (uint32_t)nf->size);
		za_put32(c + 24, bigSize ? 0xFFFFFFFFu : (uint32_t)nf->size);
		za_put16(c + 28, nameLen);
		za_put16(c + 30, extraLen);
		za_put32(c + 38, (uint32_t)0100644 << 16);   // -rw-r--r--
		za_put32(c + 42, bigOffset ? 0xFFFFFFFFu : (uint32_t)localOffset);
		memcpy(c + 46, nf->name, nameLen);
		uint8_t *e = c + 46 + nameLen;
		if (extraLen) {
			za_put16(e, 0x0001); za_put16(e + 2, (uint16_t)(extraLen - 4));
			uint8_t *z = e + 4;
			if (bigSize) { za_put64(z, nf->size); za_put64(z + 8, nf->size); z += 16; }
			if (bigOffset) za_put64(z, localOffset);
		}
		newCDLen += 46 + nameLen + extraLen;
	}

	// 4) Eski + yeni merkezi dizin, gerekirse ZIP64 kapanışı, sonra EOCD
	uint64_t newCdOffset = (uint64_t)ftello(f);
	if (za_write(f, cd, (size_t)cdSize) || za_write(f, newCD, newCDLen)) { za_error(err, errLen, "merkezi dizin yazılamadı"); goto done; }
	uint64_t newCdSize = cdSize + newCDLen;
	uint64_t total = entries + count;
	int need64 = total >= 0xFFFF || newCdOffset >= 0xFFFFFFFFull || newCdSize >= 0xFFFFFFFFull;
	if (need64) {
		uint64_t z64Offset = (uint64_t)ftello(f);
		uint8_t rec[56], loc[20];
		memset(rec, 0, sizeof(rec));
		za_put32(rec, 0x06064b50u);
		za_put64(rec + 4, 44);
		za_put16(rec + 12, (3 << 8) | 45);
		za_put16(rec + 14, 45);
		za_put64(rec + 24, total);
		za_put64(rec + 32, total);
		za_put64(rec + 40, newCdSize);
		za_put64(rec + 48, newCdOffset);
		memset(loc, 0, sizeof(loc));
		za_put32(loc, 0x07064b50u);
		za_put64(loc + 8, z64Offset);
		za_put32(loc + 16, 1);
		if (za_write(f, rec, 56) || za_write(f, loc, 20)) { za_error(err, errLen, "ZIP64 kaydı yazılamadı"); goto done; }
	}
	uint8_t end[22];
	memset(end, 0, sizeof(end));
	za_put32(end, 0x06054b50u);
	za_put16(end + 8, total >= 0xFFFF ? 0xFFFF : (uint16_t)total);
	za_put16(end + 10, total >= 0xFFFF ? 0xFFFF : (uint16_t)total);
	za_put32(end + 12, newCdSize >= 0xFFFFFFFFull ? 0xFFFFFFFFu : (uint32_t)newCdSize);
	za_put32(end + 16, newCdOffset >= 0xFFFFFFFFull ? 0xFFFFFFFFu : (uint32_t)newCdOffset);
	if (za_write(f, end, 22)) { za_error(err, errLen, "kapanış kaydı yazılamadı"); goto done; }

	// 5) Eski kapanıştan kalan fazlalığı kes
	fflush(f);
	if (ftruncate(fileno(f), ftello(f)) != 0) { za_error(err, errLen, "dosya kısaltılamadı"); goto done; }
	result = 0;

done:
	free(tail);
	free(cd);
	free(newCD);
	if (fclose(f) != 0 && result == 0) { za_error(err, errLen, "dosya kapatılamadı"); result = -1; }
	return result;
}
