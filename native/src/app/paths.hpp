#pragma once

#import <Foundation/Foundation.h>

/// Where things are: inside the app bundle normally, or wherever the environment says during development.
namespace zg::paths {

NSString* node();
NSString* agent();
NSString* claude();

/// The folder with the user's settings and the speech model.
NSString* support();
NSString* speechModel();
NSString* log();

} // namespace zg::paths
