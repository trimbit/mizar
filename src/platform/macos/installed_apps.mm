/**
 * @file src/platform/macos/installed_apps.mm
 * @brief Applications installed on this Mac, for adding them to the app list.
 */
// platform includes
#import <AppKit/AppKit.h>

// standard includes
#include <algorithm>

// local includes
#include "installed_apps.h"

namespace platf {
  namespace {
    constexpr NSInteger ICON_SIZE = 256;

    struct root_t {
      NSString *path;
      bool system;
    };

    std::vector<root_t> roots() {
      return {
        {@"/Applications", false},
        {[NSHomeDirectory() stringByAppendingPathComponent:@"Applications"], false},
        {@"/System/Applications", true},
      };
    }

    /** Name in the language of the user, without the extension some Finder settings add. */
    NSString *display_name(NSString *path) {
      NSString *name = [[NSFileManager defaultManager] displayNameAtPath:path];
      return [name.pathExtension.lowercaseString isEqualToString:@"app"] ? name.stringByDeletingPathExtension : name;
    }

    /** Whether collect() would look at this path. */
    bool is_listed_place(NSString *path) {
      if (!path || ![path.pathExtension.lowercaseString isEqualToString:@"app"] ||
          ![path isEqualToString:path.stringByStandardizingPath] || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return false;
      }
      NSString *folder = path.stringByDeletingLastPathComponent;
      const auto all = roots();
      return std::any_of(all.begin(), all.end(), [&](const auto &root) {
        return [folder isEqualToString:root.path] || [folder.stringByDeletingLastPathComponent isEqualToString:root.path];
      });
    }

    /** Applications of a folder and of its direct subfolders, such as Utilities. */
    void collect(NSString *folder, bool system, bool subfolders, std::vector<installed_app_t> &out) {
      NSFileManager *files = [NSFileManager defaultManager];
      for (NSString *entry in [files contentsOfDirectoryAtPath:folder error:nil]) {
        if ([entry hasPrefix:@"."]) {
          continue;
        }
        NSString *path = [folder stringByAppendingPathComponent:entry];
        BOOL directory = NO;
        if (![files fileExistsAtPath:path isDirectory:&directory] || !directory) {
          continue;
        }
        if (![entry.pathExtension.lowercaseString isEqualToString:@"app"]) {
          if (subfolders) {
            collect(path, system, false, out);
          }
          continue;
        }
        NSBundle *bundle = [NSBundle bundleWithPath:path];
        // Mizar itself and helpers that never show a window are of no use in a stream.
        if (!bundle.executablePath || [bundle.bundleIdentifier hasPrefix:@"io.github.trimbit.mizar"] ||
            [[bundle objectForInfoDictionaryKey:@"LSBackgroundOnly"] boolValue]) {
          continue;
        }
        out.push_back({display_name(path).UTF8String, path.UTF8String, system});
      }
    }
  }  // namespace

  std::vector<installed_app_t> installed_apps() {
    std::vector<installed_app_t> apps;
    @autoreleasepool {
      for (const auto &root : roots()) {
        collect(root.path, root.system, true, apps);
      }
      std::stable_sort(apps.begin(), apps.end(), [](const auto &a, const auto &b) {
        return a.system != b.system ? b.system : [@(a.name.c_str()) localizedStandardCompare:@(b.name.c_str())] == NSOrderedAscending;
      });
    }
    return apps;
  }

  std::string installed_app_icon(const std::string &path) {
    std::string png;
    @autoreleasepool {
      NSString *app = @(path.c_str());
      if (!is_listed_place(app)) {
        return png;
      }
      NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
                                                                         pixelsWide:ICON_SIZE
                                                                         pixelsHigh:ICON_SIZE
                                                                      bitsPerSample:8
                                                                    samplesPerPixel:4
                                                                           hasAlpha:YES
                                                                           isPlanar:NO
                                                                     colorSpaceName:NSDeviceRGBColorSpace
                                                                        bytesPerRow:0
                                                                       bitsPerPixel:0];
      [NSGraphicsContext saveGraphicsState];
      [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap]];
      [[[NSWorkspace sharedWorkspace] iconForFile:app] drawInRect:NSMakeRect(0, 0, ICON_SIZE, ICON_SIZE)];
      [NSGraphicsContext restoreGraphicsState];
      NSData *data = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
      png.assign(static_cast<const char *>(data.bytes), data.length);
    }
    return png;
  }
}  // namespace platf
