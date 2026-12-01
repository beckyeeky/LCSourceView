#import "Installed.h"

NSDictionary *LCSVReadUpdatePlist(NSURL *url);
BOOL LCSVWriteUpdatePlist(NSDictionary *plist, NSURL *url, NSError **error);
NSDictionary *LCSVTargetSnapshot(NSURL *target);
NSDictionary *LCSVUpdateSettings(NSDictionary *snapshot);
NSURL *LCSVUpdateWorkspace(NSURL *applications);
BOOL LCSVActivateUpdate(NSURL *work, NSURL *applications, NSDictionary *receipt);
