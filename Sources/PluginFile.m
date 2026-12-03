#import "PluginFile.h"
#import <CommonCrypto/CommonDigest.h>
#import <arpa/inet.h>
#import <errno.h>
#import <mach-o/fat.h>
#import <libkern/OSByteOrder.h>
#import <limits.h>
#import <fcntl.h>
#import <sys/file.h>
#import <unistd.h>

NSString *LCSVCanonicalTweakPath(NSURL *url) {
    const char *path = url.fileSystemRepresentation;
    char canonical[PATH_MAX];
    if (!path || !realpath(path, canonical)) return nil;
    return [NSFileManager.defaultManager stringWithFileSystemRepresentation:canonical length:strlen(canonical)];
}

NSString *LCSVRelativeTweakPath(NSString *root, NSString *path) {
    NSString *prefix = [root stringByAppendingString:@"/"];
    return [path hasPrefix:prefix] && path.length > prefix.length ? [path substringFromIndex:prefix.length] : nil;
}

BOOL LCSVPluginFileWasRemoved(NSURL *url) {
    const char *path = url.fileSystemRepresentation;
    if (!path) return NO;
    struct stat file;
    if (lstat(path, &file) == 0) return !S_ISREG(file.st_mode);
    return errno == ENOENT || errno == ENOTDIR;
}

BOOL LCSVIsNativeTweakPath(NSString *relativePath, BOOL shared) {
    return !shared && relativePath.length && ![relativePath containsString:@"/"];
}

// Read the identity and the signature range from the same thin device image.
static BOOL ReadDeviceImage(NSData *data, NSString **name, NSString **version,
                            struct linkedit_data_command *signature) {
    *signature = (struct linkedit_data_command){0};
    if (data.length < sizeof(struct mach_header_64)) return NO;
    const struct mach_header_64 *header = data.bytes;
    if (header->magic != MH_MAGIC_64 || header->filetype != MH_DYLIB || header->cputype != CPU_TYPE_ARM64 ||
        header->sizeofcmds > data.length - sizeof(*header)) return NO;
    NSUInteger offset = sizeof(*header), end = offset + header->sizeofcmds;
    NSString *installName = nil;
    uint32_t currentVersion = 0;
    BOOL deviceBuild = NO;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (end - offset < sizeof(struct load_command)) return NO;
        const struct load_command *cmd = (const void *)((const uint8_t *)data.bytes + offset);
        if (cmd->cmdsize < sizeof(*cmd) || cmd->cmdsize % 8 || cmd->cmdsize > end - offset) return NO;
        if (cmd->cmd == LC_ID_DYLIB) {
            const struct dylib_command *idCommand = (const void *)cmd;
            if (cmd->cmdsize < sizeof(*idCommand)) return NO;
            uint32_t start = idCommand->dylib.name.offset;
            if (installName || start < sizeof(*idCommand) || start >= cmd->cmdsize) return NO;
            const char *value = (const char *)cmd + start;
            const char *terminator = memchr(value, 0, cmd->cmdsize - start);
            if (!terminator || terminator == value) return NO;
            installName = [[NSString alloc] initWithBytes:value length:(NSUInteger)(terminator - value)
                                                encoding:NSUTF8StringEncoding];
            if (!installName.length) return NO;
            currentVersion = idCommand->dylib.current_version;
        } else if (cmd->cmd == LC_BUILD_VERSION) {
            const struct build_version_command *build = (const void *)cmd;
            if (cmd->cmdsize < sizeof(*build) || build->platform != PLATFORM_IOS) return NO;
            deviceBuild = YES;
        } else if (cmd->cmd == LC_VERSION_MIN_IPHONEOS) {
            if (cmd->cmdsize < sizeof(struct version_min_command)) return NO;
            deviceBuild = YES;
        } else if (cmd->cmd == LC_CODE_SIGNATURE) {
            if (signature->datasize || cmd->cmdsize < sizeof(*signature)) return NO;
            memcpy(signature, cmd, sizeof(*signature));
        }
        offset += cmd->cmdsize;
    }
    if (!installName || !deviceBuild || offset != end ||
        (signature->datasize && (signature->dataoff < end || signature->dataoff > data.length ||
         signature->datasize > data.length - signature->dataoff))) return NO;
    if (name) *name = installName;
    if (version) {
        *version = currentVersion ? [NSString stringWithFormat:@"%u.%u.%u",
                                     currentVersion >> 16, currentVersion >> 8 & 255, currentVersion & 255] : nil;
    }
    return YES;
}

NSData *LCSVDevicePlugin(NSData *data, NSString **name, NSString **version, struct linkedit_data_command *signature) {
    struct linkedit_data_command signatureInfo;
    if (!signature) signature = &signatureInfo;
    if (data.length > LCSVMaxPluginSize) return nil;
    if (ReadDeviceImage(data, name, version, signature)) return data;
    if (data.length < sizeof(struct fat_header)) return nil;
    const struct fat_header *header = data.bytes;
    uint32_t magic = ntohl(header->magic), count = ntohl(header->nfat_arch);
    if (magic != FAT_MAGIC && magic != FAT_MAGIC_64) return nil;
    NSUInteger entrySize = magic == FAT_MAGIC ? sizeof(struct fat_arch) : sizeof(struct fat_arch_64);
    if (count > 32 || count > (data.length - sizeof(*header)) / entrySize) return nil;
    NSUInteger tableEnd = sizeof(*header) + count * entrySize;
    for (uint32_t index = 0; index < count; index++) {
        const void *entry = (const uint8_t *)data.bytes + sizeof(*header) + index * entrySize;
        uint64_t offset, size;
        if (magic == FAT_MAGIC) {
            const struct fat_arch *arch = entry;
            if (ntohl(arch->cputype) != CPU_TYPE_ARM64 || ntohl(arch->cpusubtype) != CPU_SUBTYPE_ARM64_ALL) continue;
            offset = ntohl(arch->offset);
            size = ntohl(arch->size);
        } else {
            const struct fat_arch_64 *arch = entry;
            if (ntohl(arch->cputype) != CPU_TYPE_ARM64 || ntohl(arch->cpusubtype) != CPU_SUBTYPE_ARM64_ALL) continue;
            offset = OSSwapBigToHostInt64(arch->offset);
            size = OSSwapBigToHostInt64(arch->size);
        }
        if (offset < tableEnd || offset > data.length || size > data.length - offset) continue;
        NSData *slice = [data subdataWithRange:NSMakeRange((NSUInteger)offset, (NSUInteger)size)];
        if (ReadDeviceImage(slice, name, version, signature)) return slice;
    }
    return nil;
}

BOOL LCSVPluginSignature(NSData *data, struct linkedit_data_command *signature) {
    NSString *name = nil;
    return ReadDeviceImage(data, &name, NULL, signature) && signature->datasize &&
        [name isEqual:@"@rpath/LCSourceView.dylib"];
}

NSString *LCSVFloatingMenuVersion(NSData *deviceImage) {
    // Upstream publishes FM_MENU_VERSION as a literal and leaves LC_ID_DYLIB's version at zero.
    const char marker[] = "LCFloatingMenu.updateIndicator.latestVersion";
    const uint8_t *bytes = deviceImage.bytes;
    if (deviceImage.length < sizeof(struct mach_header_64)) return nil;
    const struct mach_header_64 *header = deviceImage.bytes;
    NSUInteger offset = sizeof(*header), end = offset + header->sizeofcmds;
    if (header->magic != MH_MAGIC_64 || end > deviceImage.length) return nil;
    for (uint32_t index = 0; index < header->ncmds; index++) {
        if (end - offset < sizeof(struct load_command)) return nil;
        const struct load_command *command = (const void *)(bytes + offset);
        if (command->cmdsize < sizeof(*command) || command->cmdsize > end - offset) return nil;
        offset += command->cmdsize;
        if (command->cmd != LC_SEGMENT_64 || command->cmdsize < sizeof(struct segment_command_64)) continue;
        const struct segment_command_64 *segment = (const void *)command;
        if (strncmp(segment->segname, "__TEXT", sizeof(segment->segname)) ||
            segment->nsects > (command->cmdsize - sizeof(*segment)) / sizeof(struct section_64)) continue;
        const struct section_64 *sections = (const void *)(segment + 1);
        for (uint32_t s = 0; s < segment->nsects; s++) {
            const struct section_64 *section = &sections[s];
            if (strncmp(section->sectname, "__cstring", sizeof(section->sectname)) ||
                section->offset > deviceImage.length || section->size > deviceImage.length - section->offset) continue;
            const char *start = (const char *)bytes + section->offset, *limit = start + section->size;
            NSString *version = nil;
            BOOL identified = NO;
            for (const char *value = start; value < limit;) {
                const char *next = memchr(value, 0, (size_t)(limit - value));
                if (!next) return nil;
                NSUInteger length = (NSUInteger)(next - value);
                if (length == sizeof(marker) - 1 && !memcmp(value, marker, length)) identified = YES;
                if (length >= 5 && length <= 16 && value[0] >= '0' && value[0] <= '9') {
                    NSString *literal = [[NSString alloc] initWithBytes:value length:length encoding:NSASCIIStringEncoding];
                    if (literal && [literal rangeOfString:@"^[0-9]+\\.[0-9]+\\.[0-9]+$"
                                                   options:NSRegularExpressionSearch].location != NSNotFound &&
                        [literal rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location == NSNotFound) {
                        if (version && ![version isEqual:literal]) return nil;
                        version = literal;
                    }
                }
                value = next + 1;
            }
            return identified ? version : nil;
        }
    }
    return nil;
}

static BOOL MatchesDigest(NSData *data, LCSVPluginRelease *release) {
    if (!data.length || data.length > LCSVMaxPluginSize || (release.size && data.length != release.size)) return NO;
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

NSData *LCSVVerifiedPluginDownload(NSData *data, LCSVPluginRelease *release, NSString *installedName) {
    if (!installedName.length || !MatchesDigest(data, release)) return nil;
    NSString *name = nil;
    NSData *image = LCSVDevicePlugin(data, &name, NULL, NULL);
    if (!image || ![name.pathExtension isEqual:@"dylib"]) return nil;
    if ([installedName isEqual:name]) return image;
    if ([installedName isEqual:@"@rpath/LCSourceView.dylib"]) return nil;
    NSString *oldStem = nil, *newStem = nil;
    LCSVPluginFilenameVersion(installedName, &oldStem);
    LCSVPluginFilenameVersion(name, &newStem);
    return [oldStem isEqual:newStem] ? image : nil;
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
