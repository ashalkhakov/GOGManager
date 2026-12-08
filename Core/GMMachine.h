// GMMachine: this computer as the server knows it among those reporting
// their installs: an id made once and kept (machine.json in GMInstalls'
// folder), its host name, its system (GMThisOS).
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GMMachine : NSObject
+ (GMMachine *)thisMachine;
// The same, its id kept in file (made when missing).
+ (GMMachine *)machineKeptIn:(NSURL *)file;
@property (nonatomic, readonly, copy) NSString *machineID;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *os;
@end

NS_ASSUME_NONNULL_END
