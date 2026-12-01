#import "Catalog.h"

// The caller owns an empty temporary directory and removes it on failure.
NSURL *LCSVExtractUpdate(NSURL *ipa, NSURL *directory, LCSVApp *app, NSError **error);
