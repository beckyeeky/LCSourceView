#import "UpdateIPA.h"
#import "AppUpdateFiles.h"
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>

// The iPhoneOS SDK ships libarchive's link stub without its public headers.
struct archive;
struct archive_entry;
extern struct archive *archive_read_new(void);
extern int archive_read_support_format_zip(struct archive *);
extern int archive_read_open_filename(struct archive *, const char *, size_t);
extern int archive_read_next_header(struct archive *, struct archive_entry **);
extern int archive_read_data_into_fd(struct archive *, int);
extern int archive_read_free(struct archive *);
extern const char *archive_entry_pathname(struct archive_entry *);
extern mode_t archive_entry_filetype(struct archive_entry *);
extern mode_t archive_entry_perm(struct archive_entry *);
extern const char *archive_entry_hardlink(struct archive_entry *);

static BOOL SameVersion(NSString *actual, NSString *expected) {
    NSComparisonResult order;
    return [actual isEqual:expected] || (LCSVCompareVersions(actual, expected, &order) && order == NSOrderedSame);
}

static BOOL ValidExecutable(NSURL *bundle, NSDictionary *info) {
    NSString *name = [info objectForKey:@"CFBundleExecutable"];
    if (![name isKindOfClass:NSString.class] || !name.length || ![name isEqual:name.lastPathComponent] ||
        [name isEqual:@"."] || [name isEqual:@".."]) return NO;
    struct stat st;
    return lstat([[bundle.path stringByAppendingPathComponent:name] fileSystemRepresentation], &st) == 0 && S_ISREG(st.st_mode);
}

static NSString *VersionString(id value) {
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return [value isKindOfClass:NSString.class] ? value : @"";
}

NSURL *LCSVExtractUpdate(NSURL *ipa, NSURL *directory, LCSVApp *app, NSError **error) {
    NSFileManager *files = NSFileManager.defaultManager;
    struct archive *reader = archive_read_new();
    BOOL valid = reader && archive_read_support_format_zip(reader) == 0 &&
                 archive_read_open_filename(reader, ipa.path.fileSystemRepresentation, 65536) == 0;
    NSURL *bundle = nil;
    NSError *writeError = nil;
    int status = -1;
    struct archive_entry *entry;
    while (valid && (status = archive_read_next_header(reader, &entry)) == 0) {
        const char *raw = archive_entry_pathname(entry);
        NSString *path = raw ? [NSString stringWithUTF8String:raw] : nil;
        if (!path) { valid = NO; break; }
        NSArray *parts = path.pathComponents;
        if (parts.count < 2 || ![parts.firstObject isEqual:@"Payload"]) continue;
        NSString *name = [parts objectAtIndex:1];
        if (![name.pathExtension isEqual:@"app"]) continue;
        if ([parts containsObject:@".."] || (bundle && ![name isEqual:bundle.lastPathComponent])) { valid = NO; break; }
        bundle = [directory URLByAppendingPathComponent:name];
        NSArray *relative = [parts subarrayWithRange:NSMakeRange(1, parts.count - 1)];
        NSURL *item = [directory URLByAppendingPathComponent:[NSString pathWithComponents:relative]];
        mode_t type = archive_entry_filetype(entry);
        if ((type != S_IFDIR && type != S_IFREG) || archive_entry_hardlink(entry)) { valid = NO; break; }
        NSURL *parent = type == S_IFDIR ? item : item.URLByDeletingLastPathComponent;
        valid = [files createDirectoryAtURL:parent withIntermediateDirectories:YES attributes:nil error:&writeError];
        if (valid && type == S_IFREG) {
            int fd = open(item.path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600 | (archive_entry_perm(entry) & 0755));
            valid = fd >= 0 && archive_read_data_into_fd(reader, fd) == 0;
            if (fd >= 0 && close(fd) != 0) valid = NO;
        }
    }
    if (reader) archive_read_free(reader);
    if (!valid || status != 1 /* ARCHIVE_EOF */ || !bundle) {
        if (error) *error = writeError ?: LCSVError(@"IPA 解压失败或包含不支持的文件。");
        return nil;
    }
    NSDictionary *info = LCSVReadUpdatePlist([bundle URLByAppendingPathComponent:@"Info.plist"]);
    if (!ValidExecutable(bundle, info) || ![[info objectForKey:@"CFBundleIdentifier"] isEqual:app.bundleID] ||
        !SameVersion(VersionString([info objectForKey:@"CFBundleShortVersionString"]), app.version) ||
        (app.build.length && !SameVersion(VersionString([info objectForKey:@"CFBundleVersion"]), app.build)) ||
        [info objectForKey:@"LCPatchRevision"] || [info objectForKey:@"LCBundleIdentifier"] ||
        [files fileExistsAtPath:[bundle.path stringByAppendingPathComponent:@"LCAppInfo.plist"]]) {
        if (error) *error = LCSVError(@"IPA 的应用标识、版本或可执行文件与预期不符。");
        return nil;
    }
    NSURL *plugins = [bundle URLByAppendingPathComponent:@"PlugIns"];
    for (NSURL *ext in [files contentsOfDirectoryAtURL:plugins includingPropertiesForKeys:nil options:0 error:NULL]) {
        if ([ext.pathExtension isEqual:@"appex"] && !ValidExecutable(ext, LCSVReadUpdatePlist([ext URLByAppendingPathComponent:@"Info.plist"]))) {
            if (error) *error = LCSVError(@"IPA 的扩展不完整。");
            return nil;
        }
    }
    return bundle;
}
