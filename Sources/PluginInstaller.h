#import "PluginRelease.h"

void LCSVRecordLoadedPlugin(void);

// Called from the download task while its temporary URL is valid.
// Always delivers the signing/install result on the main queue.
void LCSVInstallPlugin(NSURL *download, LCSVPluginRelease *release, void (^completion)(NSError *));
