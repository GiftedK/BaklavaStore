#ifndef BSZIPAPPEND_H
#define BSZIPAPPEND_H

#include <stdint.h>
#include <stddef.h>

// Var olan bir zip dosyasının sonuna yeni (sıkıştırmasız) dosyalar ekler.
// Dosyanın tamamı yeniden yazılmaz: eski merkezi dizin okunur, yeni kayıtlar onun yerine yazılır,
// sonra eski + yeni merkezi dizin ve kapanış kaydı eklenir. Birkaç GB'lık IPA'larda da hızlıdır.
// Gerekirse ZIP64 kullanılır. Saf C'dir (Linux'ta da test edilebilir).

typedef struct {
	const char *name;       // zip içindeki yol, ör. "Payload/Foo.app/SC_Info/Foo.sinf"
	const uint8_t *data;
	uint64_t size;
} BSZipNewFile;

// Başarılıysa 0, hata olursa -1 döner ve err'e kısa bir açıklama yazar.
int BSZipAppendFiles(const char *path, const BSZipNewFile *files, size_t count, char *err, size_t errLen);

#endif /* BSZIPAPPEND_H */
