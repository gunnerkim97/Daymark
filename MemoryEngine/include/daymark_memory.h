#ifndef DAYMARK_MEMORY_H
#define DAYMARK_MEMORY_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
uint32_t dm_memory_version(void);
/* Pass an immutable, NUL-terminated UTF-8 JSON object. The caller owns
   the returned NUL-terminated result and releases it exactly once.
   check_evidence accepts question, claim, quotes and optional paired
   passages. It does not use a root or access the index. */
char *dm_memory_call(const char *request);
void dm_memory_free(char *result);
#ifdef __cplusplus
}
#endif
#endif
