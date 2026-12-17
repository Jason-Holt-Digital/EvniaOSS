#include <IOKit/IOKitLib.h>
#include <stdbool.h>

// Private IOKit symbols, absent from the public SDK headers.
CFTypeRef _Nullable IOAVServiceCreateWithService(CFAllocatorRef _Nullable allocator,
                                                 io_service_t proxy) CF_RETURNS_RETAINED;
IOReturn IOAVServiceWriteI2C(CFTypeRef _Nonnull service, uint32_t chip, uint32_t address,
                            const void * _Nonnull bytes, uint32_t count);
IOReturn IOAVServiceReadI2C(CFTypeRef _Nonnull service, uint32_t chip, uint32_t address,
                           void * _Nonnull bytes, uint32_t count);

bool watchForInterruption(void);
bool interrupted(void);
