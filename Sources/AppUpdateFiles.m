#import "AppUpdateFiles.h"
#import <sys/stat.h>
#import <sys/file.h>
#import <fcntl.h>
#import <unistd.h>
#import <stdio.h>

NSDictionary *LCSVReadUpdatePlist(NSURL *url) {
    NSData *data = [NSData dataWithContentsOfFile:url.path];
    id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
    return [plist isKindOfClass:NSDictionary.class] ? plist : nil;
}

BOOL LCSVWriteUpdatePlist(NSDictionary *plist, NSURL *url, NSError **error) {
    NSData *bytes = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    return bytes && [bytes writeToURL:url options:NSDataWritingAtomic error:error];
}

NSDictionary *LCSVTargetSnapshot(NSURL *target) {
    struct stat st;
    if (lstat(target.path.fileSystemRepresentation, &st) != 0 || !S_ISDIR(st.st_mode)) return nil;
    NSDictionary *info = LCSVReadUpdatePlist([target URLByAppendingPathComponent:@"Info.plist"]);
    NSURL *url = [target URLByAppendingPathComponent:@"LCAppInfo.plist"];
    NSDictionary *settings = LCSVReadUpdatePlist(url);
    if (!info || (!settings && [NSFileManager.defaultManager fileExistsAtPath:url.path])) return nil;
    return @{@"name": target.lastPathComponent, @"inode": @(st.st_ino), @"info": info, @"settings": settings ?: @{}};
}

NSDictionary *LCSVUpdateSettings(NSDictionary *snapshot) {
    // Older hosts kept these settings in Info.plist. Never carry signing or patch state to a new binary.
    NSArray *keys = @[@"LCDataUUID", @"LCContainers", @"LCTweakFolder", @"isLocked", @"isHidden", @"doUseLCBundleId",
                      @"LCSelectedLanguage", @"LCOrientationLock", @"MultitaskSpecified", @"spoofSDKVersion",
                      @"doSymlinkInbox", @"dontLoadTweakLoader", @"dontInjectTweakLoader", @"hideLiveContainer",
                      @"fixFilePickerNew", @"fixLocalNotification", @"fixBackgroundTaskIdentifiers", @"isJITNeeded",
                      @"jitLaunchScriptJs", @"helperProcessesSupport", @"classicMode", @"lastLaunched", @"remark",
                      @"dontSign", @"selected32BitEmulator"];
    NSMutableDictionary *settings = [[snapshot objectForKey:@"settings"] mutableCopy] ?: [NSMutableDictionary new];
    [settings removeObjectsForKeys:@[@"LCPatchRevision", @"LCOrignalBundleIdentifier", @"LCJITLessSignID",
                                     @"LCExpirationDate", @"LCTeamId", @"is32bit", @"cachedColor", @"cachedColorDark",
                                     @"LCClassicModeCache", @"LCTweakLoaderCantInject", @"segCountMismatch"]];
    for (NSString *key in keys) {
        id value = [[snapshot objectForKey:@"settings"] objectForKey:key] ?: [[snapshot objectForKey:@"info"] objectForKey:key];
        if (value) [settings setObject:value forKey:key];
    }
    return settings;
}

NSURL *LCSVUpdateWorkspace(NSURL *applications) {
    NSURL *root = [applications URLByAppendingPathComponent:@".LCSourceView-updates" isDirectory:YES];
    // Distinct host installations can share Applications, but own separate pending updates.
    return [root URLByAppendingPathComponent:NSBundle.mainBundle.bundleIdentifier ?: @"local" isDirectory:YES];
}

BOOL LCSVActivateUpdate(NSURL *work, NSURL *applications, NSDictionary *receipt) {
    NSDictionary *original = [receipt objectForKey:@"original"];
    NSDictionary *replacement = [receipt objectForKey:@"replacement"];
    if (![original isKindOfClass:NSDictionary.class] || ![replacement isKindOfClass:NSDictionary.class]) return NO;
    NSString *name = [original objectForKey:@"name"];
    if (![name isKindOfClass:NSString.class] || ![name isEqual:name.lastPathComponent] || ![name.pathExtension isEqual:@"app"]) return NO;
    NSURL *target = [applications URLByAppendingPathComponent:name];
    NSURL *ready = [work URLByAppendingPathComponent:@"Replacement.app"];
    int fd = open(target.path.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return NO;
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) { close(fd); return NO; }
    NSDictionary *current = LCSVTargetSnapshot(target);
    // A process exit after the exchange but before cleanup must never swap the old bundle back.
    BOOL installed = current && [[current objectForKey:@"inode"] isEqual:[replacement objectForKey:@"inode"]];
    if (!installed && [current isEqual:original] && [LCSVTargetSnapshot(ready) isEqual:replacement])
        installed = renamex_np(ready.path.fileSystemRepresentation, target.path.fileSystemRepresentation, RENAME_SWAP) == 0;
    close(fd);
    return installed;
}
