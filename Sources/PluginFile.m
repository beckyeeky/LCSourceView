#import "PluginFile.h"
#import <CommonCrypto/CommonDigest.h>
#import <fcntl.h>
#import <sys/file.h>
#import <unistd.h>

// Read the identity and the signature range from the same thin device image.
BOOL LCSVPluginSignature(NSData *data, struct linkedit_data_command *signature) {
    *signature = (struct linkedit_data_command){0};
    if (data.length < sizeof(struct mach_header_64)) return NO;
    const struct mach_header_64 *header = data.bytes;
    if (header->magic != MH_MAGIC_64 || header->filetype != MH_DYLIB || header->cputype != CPU_TYPE_ARM64 ||
        header->sizeofcmds > data.length - sizeof(*header)) return NO;
    NSUInteger offset = sizeof(*header), end = offset + header->sizeofcmds;
    BOOL identified = NO, deviceBuild = NO;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (end - offset < sizeof(struct load_command)) return NO;
        const struct load_command *cmd = (const void *)((const uint8_t *)data.bytes + offset);
        if (cmd->cmdsize < sizeof(*cmd) || cmd->cmdsize % 8 || cmd->cmdsize > end - offset) return NO;
        if (cmd->cmd == LC_ID_DYLIB) {
            const struct dylib_command *idCommand = (const void *)cmd;
            if (cmd->cmdsize < sizeof(*idCommand)) return NO;
            uint32_t start = idCommand->dylib.name.offset;
            const char name[] = "@rpath/LCSourceView.dylib";
            if (identified || start < sizeof(*idCommand) || start > cmd->cmdsize || cmd->cmdsize - start < sizeof(name) ||
                memcmp((const char *)cmd + start, name, sizeof(name))) return NO;
            identified = YES;
        } else if (cmd->cmd == LC_BUILD_VERSION) {
            const struct build_version_command *build = (const void *)cmd;
            if (cmd->cmdsize < sizeof(*build) || build->platform != PLATFORM_IOS) return NO;
            deviceBuild = YES;
        } else if (cmd->cmd == LC_CODE_SIGNATURE) {
            if (signature->datasize || cmd->cmdsize < sizeof(*signature)) return NO;
            memcpy(signature, cmd, sizeof(*signature));
        }
        offset += cmd->cmdsize;
    }
    return identified && deviceBuild && offset == end && signature->datasize && signature->dataoff >= end &&
        signature->dataoff <= data.length && signature->datasize <= data.length - signature->dataoff;
}

static BOOL MatchesDigest(NSData *data, LCSVPluginRelease *release) {
    if (data.length != release.size) return NO;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *hex = [NSMutableString new];
    for (NSUInteger i = 0; i < sizeof(hash); i++) [hex appendFormat:@"%02x", hash[i]];
    return [hex isEqualToString:release.digest];
}

BOOL LCSVPluginDownloadIsValid(NSData *data, LCSVPluginRelease *release) {
    struct linkedit_data_command signature = {0};
    return MatchesDigest(data, release) && LCSVPluginSignature(data, &signature);
}

BOOL LCSVCommitPluginFile(NSURL *stage, NSURL *destination, const struct stat *original) {
    // Lock the old inode and recheck its name under the lock. Two hosts signing
    // different staging files can only replace the captured installation once.
    int fd = open(destination.path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return NO;
    struct stat current;
    BOOL ok = flock(fd, LOCK_EX | LOCK_NB) == 0 &&
        lstat(destination.path.fileSystemRepresentation, &current) == 0 &&
        current.st_dev == original->st_dev && current.st_ino == original->st_ino &&
        chmod(stage.path.fileSystemRepresentation, current.st_mode & 0777) == 0 &&
        rename(stage.path.fileSystemRepresentation, destination.path.fileSystemRepresentation) == 0;
    close(fd);
    return ok;
}
