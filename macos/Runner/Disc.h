#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// How far it is: "prepare", "erase", "write", "finish" or "check", and 0 to 1.
/// NO = stop.
typedef BOOL (^BurnReport)(NSString *phase, double part);

/// CDs and DVDs, with Apple's DiscRecording. Its Swift half is in Burn.swift.
@interface Disc : NSObject

/// The drives that can write, and what is in them.
+ (NSArray<NSDictionary<NSString *, id> *> *)burners;

/// Both take minutes and return "ok", "cancelled" or what went wrong. `erase`
/// clears a disc that has something on it; without it such a disc is refused.
/// `big`: one of the files is 4 GB or more.
+ (NSString *)burnFiles:(NSArray<NSString *> *)paths name:(NSString *)name big:(BOOL)big on:(NSString *)burner
                  erase:(BOOL)erase check:(BOOL)check report:(BurnReport)report;
+ (NSString *)burnImage:(NSString *)path on:(NSString *)burner erase:(BOOL)erase check:(BOOL)check report:(BurnReport)report;

/// The contents of a disc with these files, and its size in blocks of 2 KB.
+ (id)trackWithFiles:(NSArray<NSString *> *)paths name:(NSString *)name big:(BOOL)big;
+ (uint64_t)blocksOf:(id)track;

/// Opens a drive such as /dev/rdisk4 for reading and writing. macOS asks for
/// the password of an administrator. -1 = refused.
+ (int)openDrive:(NSString *)device;

@end

NS_ASSUME_NONNULL_END
