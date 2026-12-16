#ifndef BSZIPREADER_H
#define BSZIPREADER_H

#include <stdint.h>
#include <stddef.h>

// Basit zip okuyucu (IPA'ların içine bakmak için).
// Sıkıştırmasız (stored) ve deflate kayıtlarını, ZIP64'ü destekler.
// Deflate için sistemdeki zlib çalışma anında yüklenir, ayrıca link etmeye gerek yoktur.

typedef struct {
	char *name;
	uint64_t compressedSize;
	uint64_t size;
	uint64_t localOffset;
	uint16_t method;          // 0 = stored, 8 = deflate
} BSZipEntry;

typedef struct BSZipArchive BSZipArchive;

BSZipArchive *BSZipOpen(const char *path);
void BSZipClose(BSZipArchive *zip);

size_t BSZipCount(BSZipArchive *zip);
const BSZipEntry *BSZipEntryAt(BSZipArchive *zip, size_t index);
const BSZipEntry *BSZipFind(BSZipArchive *zip, const char *name);

// Kaydın verisinin ilk maxBytes baytını (0 = tamamı) okur.
// Başarılıysa okunan uzunluğu döner ve *out'a malloc ile ayrılmış tamponu yazar (free ile serbest bırakılır).
// Hata olursa -1 döner.
int64_t BSZipRead(BSZipArchive *zip, const BSZipEntry *entry, uint64_t maxBytes, uint8_t **out);

// Sıkıştırmasız kayıtlar için verinin dosyadaki başlangıç konumu (-1 = hata ya da sıkıştırılmış)
int64_t BSZipStoredDataOffset(BSZipArchive *zip, const BSZipEntry *entry);

// Zip dosyasının kendisini okumak için (stored kayıtlarda doğrudan okuma)
size_t BSZipReadRaw(BSZipArchive *zip, uint64_t offset, void *buffer, size_t length);

// Bellekteki ham deflate verisini açar. Başarılıysa açılan boyutu döner (outSize'a eşit), *out free() ile bırakılır.
int64_t BSZipInflateBuffer(const uint8_t *in, size_t inLen, uint64_t outSize, uint8_t **out);

#endif /* BSZIPREADER_H */
