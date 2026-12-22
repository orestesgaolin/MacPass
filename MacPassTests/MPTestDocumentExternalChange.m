//
//  MPTestDocumentExternalChange.m
//  MacPassTests
//
//  Exercises an open, unlocked document while something else (e.g. a OneDrive or Dropbox client)
//  touches or replaces the database file on disk.
//

#import <XCTest/XCTest.h>
#import <KeePassKit/KeePassKit.h>
#import <fcntl.h>
#import <sys/stat.h>

#import "MPDocument.h"
#import "MPSettingsHelper.h"

@interface MPTestDocumentExternalChange : XCTestCase

@property (strong) NSURL *directory;
@property (strong) NSURL *url;
@property (strong) MPDocument *document;
@property (strong) KPKCompositeKey *key;
@property (copy) NSDictionary *argumentDomain;
@property (strong) NSNumber *didSave;

@end

@implementation MPTestDocumentExternalChange

- (void)setUp {
  [super setUp];
  self.key = [self keyWithPassword:@"1234"];
  self.directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
  XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:nil error:nil]);
  self.url = [self.directory URLByAppendingPathComponent:@"Synced.kdbx"];
  self.argumentDomain = [NSUserDefaults.standardUserDefaults volatileDomainForName:NSArgumentDomain];
  [self useStrategy:MPFileChangeStrategyMerge];

  [self writeTree:[[KPKTree alloc] initWithTemplateContents] key:self.key];
  [NSDocumentController.sharedDocumentController openDocumentWithContentsOfURL:self.url display:YES completionHandler:^(NSDocument *document, BOOL alreadyOpen, NSError *error) {
    self.document = (MPDocument *)document;
  }];
  XCTAssertTrue([self waitUntil:^{ return (BOOL)(self.document != nil); }]);
  XCTAssertTrue([self.document unlockWithPassword:self.key keyFileURL:nil error:nil]);
}

- (void)tearDown {
  [self dismissSheet];
  [self.document updateChangeCount:NSChangeCleared];
  [self.document close];
  self.document = nil;
  [NSUserDefaults.standardUserDefaults setVolatileDomain:self.argumentDomain forName:NSArgumentDomain];
  [NSFileManager.defaultManager removeItemAtURL:self.directory error:nil];
  [super tearDown];
}

#pragma mark File is replaced but has the same content

- (void)testSavingWorksAfterSyncClientReplacedFile {
  [self addEntry:@"First"];
  XCTAssertTrue([self save]);

  [self syncClient:^{ [self replaceFileWithIdenticalCopy]; }];
  XCTAssertTrue([self waitUntilDocumentKnowsFileOnDisk]);
  XCTAssertFalse(self.document.documentEdited, @"Nothing changed, so there is nothing to save");

  [self addEntry:@"Second"];
  XCTAssertTrue([self save]);
  XCTAssertEqualObjects([self titlesOnDisk], ([NSSet setWithObjects:@"First", @"Second", nil]));
}

- (void)testSavingWorksBeforeReplacedFileIsNoticed {
  [self addEntry:@"First"];
  XCTAssertTrue([self save]);
  [self addEntry:@"Second"];

  [self replaceFileWithIdenticalCopy];
  XCTAssertTrue([self save], @"No event was processed since the file was replaced");
  XCTAssertEqualObjects([self titlesOnDisk], ([NSSet setWithObjects:@"First", @"Second", nil]));
}

- (void)testAutosavingWorksAfterSyncClientReplacedFile {
  [self addEntry:@"First"];
  XCTAssertTrue([self save]);
  [self syncClient:^{ [self replaceFileWithIdenticalCopy]; }];
  XCTAssertTrue([self waitUntilDocumentKnowsFileOnDisk]);
  [self addEntry:@"Second"];
  XCTAssertNil([self autosave]);
  XCTAssertEqualObjects([self titlesOnDisk], ([NSSet setWithObjects:@"First", @"Second", nil]));
}

- (void)testUnsavedChangesSurviveSyncClientReplacingFile {
  [self addEntry:@"First"];
  XCTAssertTrue([self save]);
  [self addEntry:@"Second"];
  [self syncClient:^{ [self replaceFileWithIdenticalCopy]; }];
  XCTAssertTrue([self waitUntilDocumentKnowsFileOnDisk]);
  [self addEntry:@"Third"];
  XCTAssertTrue([self save]);
  XCTAssertEqualObjects([self titlesOnDisk], ([NSSet setWithObjects:@"First", @"Second", @"Third", nil]));
}

- (void)testReplacedFileDoesNotAskUser {
  [self useStrategy:MPFileChangeStrategyAsk];
  [self syncClient:^{ [self replaceFileWithIdenticalCopy]; }];
  XCTAssertTrue([self waitUntilDocumentKnowsFileOnDisk]);
  XCTAssertNil(self.document.windowForSheet.attachedSheet);
}

- (void)testReplacedFileDoesNotReloadLockedDatabase {
  [self.document lockDatabase:nil];
  XCTAssertTrue([self waitUntil:^{ return self.document.encrypted; }]);
  __block NSUInteger revertCount = 0;
  id observer = [NSNotificationCenter.defaultCenter addObserverForName:MPDocumentDidRevertNotification object:self.document queue:nil usingBlock:^(NSNotification *notification) {
    revertCount++;
  }];
  [self syncClient:^{ [self replaceFileWithIdenticalCopy]; }];
  XCTAssertTrue([self waitUntilDocumentKnowsFileOnDisk]);
  XCTAssertEqual(revertCount, 0, @"Reloading discards a password that is being typed");

  [self changeFileOnDisk:^(KPKTree *tree) { [self addEntry:@"Remote" toTree:tree]; }];
  XCTAssertTrue([self waitUntil:^{ return (BOOL)(revertCount == 1); }], @"Real changes still have to be loaded");
  [NSNotificationCenter.defaultCenter removeObserver:observer];
  XCTAssertTrue([self.document unlockWithPassword:self.key keyFileURL:nil error:nil]);
  XCTAssertEqualObjects([self titlesInTree:self.document.tree], [NSSet setWithObject:@"Remote"]);
}

#pragma mark Content changes

- (void)testMergesRemoteChangeWithUnsavedLocalChange {
  [self addEntry:@"Local"];
  [self changeFileOnDisk:^(KPKTree *tree) { [self addEntry:@"Remote" toTree:tree]; }];
  NSSet *both = [NSSet setWithObjects:@"Local", @"Remote", nil];
  XCTAssertTrue([self waitUntil:^{ return [[self titlesInTree:self.document.tree] isEqualToSet:both]; }]);
  XCTAssertTrue(self.document.documentEdited);
  XCTAssertTrue([self save]);
  XCTAssertEqualObjects([self titlesOnDisk], both);
}

- (void)testMergesRemoteChangeBeforeItIsNoticedOnSave {
  [self addEntry:@"Local"];
  [self changeFileOnDisk:^(KPKTree *tree) { [self addEntry:@"Remote" toTree:tree]; }];
  XCTAssertTrue([self save], @"No event was processed since the file was replaced");
  XCTAssertEqualObjects([self titlesOnDisk], ([NSSet setWithObjects:@"Local", @"Remote", nil]));
}

/* Otherwise two computers with the same database open would keep answering each others merges with another save */
- (void)testMergingRemoteChangeWithoutLocalChangesLeavesNothingToSave {
  [self addEntry:@"Local"];
  XCTAssertTrue([self save]);
  /* the newer entry wins and dates are stored in seconds */
  [self processEventsFor:1.1];
  [self syncClient:^{
    [self changeFileOnDisk:^(KPKTree *tree) {
      [self addEntry:@"Remote" toTree:tree];
      KPKEntry *entry = [self entryWithTitle:@"Local" inTree:tree];
      [entry pushHistory];
      entry.username = @"changed remotely";
    }];
  }];
  XCTAssertTrue([self waitUntil:^{ return (BOOL)([self entryWithTitle:@"Remote" inTree:self.document.tree] != nil); }]);
  [self processEvents];
  XCTAssertEqualObjects([self entryWithTitle:@"Local" inTree:self.document.tree].username, @"changed remotely");
  XCTAssertFalse(self.document.documentEdited);
}

/* A client resolving a conflict in favour of the other computer drops changes we already saved */
- (void)testMergingOutdatedRemoteFileKeepsSavedLocalChanges {
  NSData *outdated = [NSData dataWithContentsOfURL:self.url];
  [self addEntry:@"Local"];
  XCTAssertTrue([self save]);
  KPKTree *remote = [[KPKTree alloc] initWithData:outdated key:self.key error:nil];
  [self addEntry:@"Remote" toTree:remote];
  [self syncClient:^{ [self writeTree:remote key:self.key]; }];

  XCTAssertTrue([self waitUntil:^{ return self.document.documentEdited; }]);
  XCTAssertTrue([self save]);
  XCTAssertEqualObjects([self titlesOnDisk], ([NSSet setWithObjects:@"Local", @"Remote", nil]));
}

- (void)testMergingOutdatedRemoteFileKeepsSavedLocalDeletion {
  [self addEntry:@"Deleted"];
  [self addEntry:@"Kept"];
  XCTAssertTrue([self save]);
  NSData *outdated = [NSData dataWithContentsOfURL:self.url];
  /* deletions only win if they are newer than the entry and dates are stored in seconds */
  [self processEventsFor:1.1];
  [[self entryWithTitle:@"Deleted" inTree:self.document.tree] remove];
  [self finishEditing];
  XCTAssertTrue([self save]);

  [self syncClient:^{ [outdated writeToURL:self.url atomically:YES]; }];
  XCTAssertTrue([self waitUntil:^{ return self.document.documentEdited; }]);
  XCTAssertTrue([self save]);
  XCTAssertEqualObjects([self titlesOnDisk], [NSSet setWithObject:@"Kept"]);
}

- (void)testKeepMineOverwritesRemoteChangeOnSave {
  [self useStrategy:MPFileChangeStrategyKeepMine];
  [self changeFileOnDisk:^(KPKTree *tree) { [self addEntry:@"Remote" toTree:tree]; }];
  XCTAssertTrue([self waitUntilDocumentKnowsFileOnDisk]);
  [self addEntry:@"Local"];
  XCTAssertTrue([self save]);
  XCTAssertEqualObjects([self titlesOnDisk], [NSSet setWithObject:@"Local"]);
}

- (void)testAskShowsSheetForContentChange {
  [self useStrategy:MPFileChangeStrategyAsk];
  [self changeFileOnDisk:^(KPKTree *tree) { [self addEntry:@"Remote" toTree:tree]; }];
  XCTAssertTrue([self waitUntil:^{ return (BOOL)(self.document.windowForSheet.attachedSheet != nil); }]);
}

- (void)testUnreadableRemoteFileIsNotOverwrittenSilently {
  [self addEntry:@"Local"];
  NSData *garbage = [@"half synced file" dataUsingEncoding:NSUTF8StringEncoding];
  [garbage writeToURL:self.url atomically:YES];
  XCTAssertFalse([self save]);
  XCTAssertEqualObjects([NSData dataWithContentsOfURL:self.url], garbage);
}

- (void)testMergingKeepsMasterKeyChangedRemotely {
  KPKCompositeKey *remoteKey = [self keyWithPassword:@"changed remotely"];
  [self changeFileOnDisk:^(KPKTree *tree) {
    [self addEntry:@"Remote" toTree:tree];
    tree.metaData.masterKeyChanged = [NSDate dateWithTimeIntervalSinceNow:60];
  } newKey:remoteKey];
  XCTAssertTrue([self waitUntil:^{ return (BOOL)(self.document.windowForSheet.attachedSheet != nil); }], @"Password is required");
  [self dismissSheet];
  [self.document mergeWithContentsFromURL:self.url key:remoteKey];

  [self addEntry:@"Local"];
  XCTAssertTrue([self save]);
  KPKTree *tree = [[KPKTree alloc] initWithContentsOfUrl:self.url key:remoteKey error:nil];
  XCTAssertEqualObjects([self titlesInTree:tree], ([NSSet setWithObjects:@"Local", @"Remote", nil]));
}

#pragma mark Helper

- (KPKCompositeKey *)keyWithPassword:(NSString *)password {
  return [[KPKCompositeKey alloc] initWithKeys:@[[KPKKey keyWithPassword:password]]];
}

- (void)useStrategy:(MPFileChangeStrategy)strategy {
  NSMutableDictionary *domain = [self.argumentDomain mutableCopy];
  domain[kMPSettingsKeyFileChangeStrategy] = @(strategy);
  domain[kMPSettingsKeyEnableAutosave] = @YES;
  [NSUserDefaults.standardUserDefaults setVolatileDomain:domain forName:NSArgumentDomain];
}

- (BOOL)waitUntil:(BOOL (^)(void))condition {
  NSDate *timeout = [NSDate dateWithTimeIntervalSinceNow:4];
  while(!condition()) {
    if(timeout.timeIntervalSinceNow < 0) {
      return NO;
    }
    [self processEventsFor:0.01];
  }
  return YES;
}

- (void)processEventsFor:(NSTimeInterval)seconds {
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

- (void)processEvents {
  [self processEventsFor:0.1];
}

- (NSDate *)dateOnDisk {
  return [NSFileManager.defaultManager attributesOfItemAtPath:self.url.path error:nil].fileModificationDate;
}

- (BOOL)waitUntilDocumentKnowsFileOnDisk {
  return [self waitUntil:^{ return [self.document.fileModificationDate isEqualToDate:[self dateOnDisk]]; }];
}

/*
 After uploading a file OneDrive replaces it with an identical copy. The date of the copy went through a floating point
 number and is off by about 119 nanoseconds in half of the cases, just enough to make it a different NSDate.
 */
- (void)replaceFileWithIdenticalCopy {
  NSDate *previousDate = [self dateOnDisk];
  NSURL *copyURL = [self.directory URLByAppendingPathComponent:@"Copy.tmp"];
  struct stat info;
  XCTAssertEqual(stat(self.url.fileSystemRepresentation, &info), 0);
  XCTAssertTrue([[NSData dataWithContentsOfURL:self.url] writeToURL:copyURL atomically:NO]);
  struct timespec date = info.st_mtimespec;
  date.tv_nsec += (date.tv_nsec < 500000000) ? 130 : -130;
  struct timespec dates[2] = { info.st_atimespec, date };
  XCTAssertEqual(utimensat(AT_FDCWD, copyURL.fileSystemRepresentation, dates, 0), 0);
  XCTAssertEqual(rename(copyURL.fileSystemRepresentation, self.url.fileSystemRepresentation), 0);
  XCTAssertNotEqualObjects([self dateOnDisk], previousDate);
  XCTAssertEqualWithAccuracy([[self dateOnDisk] timeIntervalSinceDate:previousDate], 0, 0.000001);
}

/* The system coordinates changes made by sync clients, so the document is asked to save first and gets notified afterwards */
- (void)syncClient:(void (^)(void))changeFile {
  __block BOOL done = NO;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateWritingItemAtURL:self.url options:NSFileCoordinatorWritingForMerging error:nil byAccessor:^(NSURL *newURL) {
      changeFile();
    }];
    dispatch_async(dispatch_get_main_queue(), ^{
      done = YES;
    });
  });
  XCTAssertTrue([self waitUntil:^{ return done; }]);
}

- (void)writeTree:(KPKTree *)tree key:(KPKCompositeKey *)key {
  NSData *data = [tree encryptWithKey:key format:KPKDatabaseFormatKdbx error:nil];
  XCTAssertTrue([data writeToURL:self.url options:NSDataWritingAtomic error:nil]);
}

- (void)changeFileOnDisk:(void (^)(KPKTree *tree))change {
  [self changeFileOnDisk:change newKey:self.key];
}

- (void)changeFileOnDisk:(void (^)(KPKTree *tree))change newKey:(KPKCompositeKey *)key {
  KPKTree *tree = [[KPKTree alloc] initWithContentsOfUrl:self.url key:self.key error:nil];
  XCTAssertNotNil(tree);
  change(tree);
  [self writeTree:tree key:key];
}

- (void)addEntry:(NSString *)title toTree:(KPKTree *)tree {
  KPKEntry *entry = [tree createEntry:tree.root];
  entry.title = title;
  [entry addToGroup:tree.root];
}

- (void)addEntry:(NSString *)title {
  [self.document createEntry:self.document.tree.root].title = title;
  [self finishEditing];
}

/* Changes are counted when NSApplication finishes the event that caused them, there are no such events while testing */
- (void)finishEditing {
  [self.document updateChangeCount:NSChangeDone];
  /* AppKit checks if autosaving is safe on the first change and blocks saving until this is done */
  [self processEvents];
}

- (KPKEntry *)entryWithTitle:(NSString *)title inTree:(KPKTree *)tree {
  for(KPKEntry *entry in tree.allEntries) {
    if([entry.title isEqualToString:title]) {
      return entry;
    }
  }
  return nil;
}

- (NSSet<NSString *> *)titlesInTree:(KPKTree *)tree {
  return [NSSet setWithArray:[tree.allEntries valueForKey:@"title"]];
}

- (NSSet<NSString *> *)titlesOnDisk {
  return [self titlesInTree:[[KPKTree alloc] initWithContentsOfUrl:self.url key:self.key error:nil]];
}

/* NO if saving failed or if it cannot finish without asking the user */
- (BOOL)save {
  self.didSave = nil;
  [self.document saveDocumentWithDelegate:self didSaveSelector:@selector(document:didSave:contextInfo:) contextInfo:NULL];
  [self waitUntil:^{ return (BOOL)(self.didSave != nil || self.document.windowForSheet.attachedSheet != nil); }];
  return self.didSave.boolValue;
}

- (void)document:(NSDocument *)document didSave:(BOOL)didSave contextInfo:(void *)contextInfo {
  self.didSave = @(didSave);
}

- (NSError *)autosave {
  __block BOOL done = NO;
  __block NSError *result = nil;
  [self.document autosaveWithImplicitCancellability:NO completionHandler:^(NSError *error) {
    result = error;
    done = YES;
  }];
  XCTAssertTrue([self waitUntil:^{ return done; }]);
  return result;
}

- (void)dismissSheet {
  NSWindow *window = self.document.windowForSheet;
  while(window.attachedSheet) {
    [window endSheet:window.attachedSheet];
  }
}

@end
