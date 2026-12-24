#import "Disc.h"

#import <DiscRecording/DiscRecording.h>
#import <sys/socket.h>

static NSString *Why(NSDictionary *status) {
  NSDictionary *error = status[DRErrorStatusKey];
  NSString *text = error[DRErrorStatusErrorStringKey];
  return text.length ? text : [NSString stringWithFormat:@"DiscRecording error %@", error[DRErrorStatusErrorKey] ?: @"?"];
}

static NSDictionary *Media(DRDevice *d) {
  NSDictionary *s = [d status];
  return [s[DRDeviceMediaStateKey] isEqual:DRDeviceMediaStateMediaPresent] ? s[DRDeviceMediaInfoKey] : nil;
}

/// "kDRDeviceMediaTypeDVDPlusRW" is DVD+RW to people.
static NSString *DiscName(NSDictionary *media) {
  NSString *type = media[DRDeviceMediaTypeKey] ?: @"";
  NSRange r = [type rangeOfString:@"MediaType"];
  NSString *t = r.location == NSNotFound ? type : [type substringFromIndex:NSMaxRange(r)];
  NSDictionary *names = @{
    @"CDR" : @"CD-R", @"CDRW" : @"CD-RW", @"DVDR" : @"DVD-R", @"DVDRW" : @"DVD-RW", @"DVDRAM" : @"DVD-RAM",
    @"DVDPlusR" : @"DVD+R", @"DVDPlusRW" : @"DVD+RW", @"DVDPlusRDoubleLayer" : @"DVD+R DL", @"DVDRDualLayer" : @"DVD-R DL",
    @"BDR" : @"BD-R", @"BDRE" : @"BD-RE",
  };
  return names[t] ?: @"Disc";
}

@implementation Disc

+ (NSArray<NSDictionary<NSString *, id> *> *)burners {
  NSMutableArray *out = [NSMutableArray array];
  for (DRDevice *d in [DRDevice devices]) {
    NSDictionary *info = [d info];
    NSDictionary *can = info[DRDeviceWriteCapabilitiesKey];
    NSString *path = info[DRDeviceIORegistryEntryPathKey];
    if (![can[DRDeviceCanWriteKey] boolValue] || !path) continue;
    NSDictionary *media = Media(d);
    const BOOL blank = [media[DRDeviceMediaIsBlankKey] boolValue], erasable = [media[DRDeviceMediaIsErasableKey] boolValue];
    const long long blocks = [media[DRDeviceMediaBlocksFreeKey] longLongValue] + [media[DRDeviceMediaBlocksUsedKey] longLongValue];
    // A pressed disc has no room and cannot be erased.
    const BOOL usable = media && (blank || erasable || [media[DRDeviceMediaBlocksFreeKey] longLongValue] > 0);
    [out addObject:@{
      @"id" : path,
      @"name" : [d displayName] ?: @"",
      @"disc" : usable ? DiscName(media) : @"",
      @"blank" : @(blank),
      @"erasable" : @(erasable),
      @"size" : @(blocks * 2048),
    }];
  }
  return out;
}

+ (id)trackWithFiles:(NSArray<NSString *> *)paths name:(NSString *)name big:(BOOL)big {
  DRFolder *root = [DRFolder virtualFolderWithName:name.length ? name : @"DISC"];
  for (NSString *p in paths) {
    BOOL dir = NO;
    [NSFileManager.defaultManager fileExistsAtPath:p isDirectory:&dir];
    [root addChild:dir ? (DRFSObject *)[DRFolder folderWithPath:p] : [DRFile fileWithPath:p]];
  }
  // The older formats end at 4 GB for each file.
  [root setExplicitFilesystemMask:big ? DRFilesystemInclusionMaskUDF
                                      : DRFilesystemInclusionMaskISO9660 | DRFilesystemInclusionMaskJoliet | DRFilesystemInclusionMaskUDF];
  return [DRTrack trackForRootFolder:root];
}

+ (uint64_t)blocksOf:(id)track {
  return [(DRTrack *)track estimateLength];
}

+ (NSString *)burnFiles:(NSArray<NSString *> *)paths name:(NSString *)name big:(BOOL)big on:(NSString *)burner
                  erase:(BOOL)erase check:(BOOL)check report:(BurnReport)report {
  report(@"prepare", 0);
  DRTrack *track = [self trackWithFiles:paths name:name big:big];
  return [self burn:track blocks:[self blocksOf:track] on:burner erase:erase check:check report:report];
}

+ (NSString *)burnImage:(NSString *)path on:(NSString *)burner erase:(BOOL)erase check:(BOOL)check report:(BurnReport)report {
  report(@"prepare", 0);
  id layout = [DRBurn layoutForImageFile:path];
  if (!layout) return @"This file is not a disc image.";
  const uint64_t bytes = [[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileSize];
  return [self burn:layout blocks:(bytes + 2047) / 2048 on:burner erase:erase check:check report:report];
}

+ (NSString *)burn:(id)layout blocks:(uint64_t)blocks on:(NSString *)burner erase:(BOOL)erase check:(BOOL)check report:(BurnReport)report {
  DRDevice *d = [DRDevice deviceForIORegistryEntryPath:burner];
  NSDictionary *media = d ? Media(d) : nil;
  if (!media) return @"There is no disc in the drive.";
  const uint64_t room = [media[DRDeviceMediaBlocksFreeKey] unsignedLongLongValue] + [media[DRDeviceMediaBlocksUsedKey] unsignedLongLongValue];
  if (blocks > room) return @"There is not enough space on the disc.";
  if (![media[DRDeviceMediaIsBlankKey] boolValue]) {
    if (!erase || ![media[DRDeviceMediaIsErasableKey] boolValue]) return @"The disc is not blank.";
    if (!report(@"erase", 0)) return @"cancelled";
    DRErase *e = [DRErase eraseForDevice:d];
    [e setEraseType:DREraseTypeQuick];
    [e start];
    NSString *failure = [self follow:^{ return [e status]; } stop:nil erasing:YES report:report];
    if (failure) return failure;
    // The drive needs a moment to see that the disc is blank now.
    for (int i = 0; i < 120 && ![Media(d)[DRDeviceMediaIsBlankKey] boolValue]; i++) [NSThread sleepForTimeInterval:0.5];
  }
  if (!report(@"prepare", 0)) return @"cancelled";
  DRBurn *b = [DRBurn burnForDevice:d];
  [b setProperties:@{
    DRBurnVerifyDiscKey : @(check),
    // Closed, so that every drive and player reads it.
    DRBurnAppendableKey : @NO,
    DRBurnCompletionActionKey : DRBurnCompletionActionEject,
  }];
  [b writeLayout:layout];
  return [self follow:^{ return [b status]; } stop:^{ [b abort]; } erasing:NO report:report] ?: @"ok";
}

/// Waits for the end; nil when all went well.
+ (nullable NSString *)follow:(NSDictionary * (^)(void))status stop:(nullable void (^)(void))stop erasing:(BOOL)erasing report:(BurnReport)report {
  BOOL stopped = NO;
  while (YES) {
    NSDictionary *s = status();
    NSString *state = s[DRStatusStateKey];
    if ([state isEqual:DRStatusStateDone]) return stopped ? @"cancelled" : nil;
    if ([state isEqual:DRStatusStateFailed]) return stopped ? @"cancelled" : Why(s);
    const double part = MAX(0, MIN(1, [s[DRStatusPercentCompleteKey] doubleValue]));
    NSString *phase = @"finish";
    if (erasing) {
      phase = @"erase";
    } else if ([state isEqual:DRStatusStateTrackWrite]) {
      phase = @"write";
    } else if ([state isEqual:DRStatusStateVerifying]) {
      phase = @"check";
    } else if (!state || [state isEqual:DRStatusStateNone] || [state isEqual:DRStatusStatePreparing] ||
               [state isEqual:DRStatusStateSessionOpen] || [state isEqual:DRStatusStateTrackOpen]) {
      phase = @"prepare";
    }
    if (!report(phase, part) && stop && !stopped) {
      stopped = YES;
      stop();
    }
    [NSThread sleepForTimeInterval:0.3];
  }
}

+ (int)openDrive:(NSString *)device {
  int pair[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair) != 0) return -1;
  // macOS's own tool: it asks for the password, opens the drive and hands the
  // open file back, so that nothing of this app runs as an administrator.
  NSTask *t = [[NSTask alloc] init];
  t.executableURL = [NSURL fileURLWithPath:@"/usr/libexec/authopen"];
  t.arguments = @[ @"-stdoutpipe", @"-o", [NSString stringWithFormat:@"%d", O_RDWR], device ];
  t.standardOutput = [[NSFileHandle alloc] initWithFileDescriptor:pair[1] closeOnDealloc:NO];
  const BOOL started = [t launchAndReturnError:nil];
  close(pair[1]);
  int fd = -1;
  if (started) {
    char byte[64];
    struct iovec io = {byte, sizeof(byte)};
    char control[CMSG_SPACE(sizeof(int))];
    struct msghdr m = {0};
    m.msg_iov = &io;
    m.msg_iovlen = 1;
    m.msg_control = control;
    m.msg_controllen = sizeof(control);
    // Ends without a file when the person says no.
    if (recvmsg(pair[0], &m, 0) > 0) {
      struct cmsghdr *c = CMSG_FIRSTHDR(&m);
      if (c && c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_RIGHTS) memcpy(&fd, CMSG_DATA(c), sizeof(fd));
    }
    [t waitUntilExit];
  }
  close(pair[0]);
  return fd;
}

@end
