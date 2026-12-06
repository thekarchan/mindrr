#include <CoreServices/CoreServices.h>
#include <stdio.h>

// Finder's icon view background setting still consumes a classic Alias record.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "Usage: %s background-path\n", argv[0]);
        return 1;
    }

    FSRef target;
    OSStatus status = FSPathMakeRef((const UInt8 *)argv[1], &target, NULL);
    if (status != noErr) {
        fprintf(stderr, "Cannot find the Finder background (%d)\n", (int)status);
        return 1;
    }

    AliasHandle alias = NULL;
    status = FSNewAlias(NULL, &target, &alias);
    if (status != noErr || alias == NULL) {
        fprintf(stderr, "Cannot create the Finder background alias (%d)\n", (int)status);
        return 1;
    }

    Handle handle = (Handle)alias;
    Size length = GetHandleSize(handle);
    size_t written = length > 0 ? fwrite(*handle, 1, (size_t)length, stdout) : 0;
    DisposeHandle(handle);
    return length > 0 && written == (size_t)length ? 0 : 1;
}
#pragma clang diagnostic pop
