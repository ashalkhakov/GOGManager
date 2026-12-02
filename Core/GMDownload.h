// GMDownload: The items fetching files this one left to them (the same
// file at the same name, fetched once): their ids, comma-separated. -->
// <attribute name="shares" optional="YES" attributeType="String"/>
// <attribute name="reconcile" attributeType="Boolean"
// defaultValueString="NO" usesScalarValueType="YES"/> <attribute
// name="swept" attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <attribute name="unheld"
// attributeType="Integer 16" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="bytesDone"
// attributeType="Integer 64" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="bytesTotal"
// attributeType="Integer 64" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="rate"
// attributeType="Integer 64" defaultValueString="0"
// usesScalarValueType="YES"/> <relationship name="members" optional="YES"
// toMany="YES" deletionRule="Cascade" destinationEntity="Download"
// inverseName="item" inverseEntity="Download"/> <uniquenessConstraints>
// <uniquenessConstraint> <constraint value="itemID"/>
// </uniquenessConstraint> </uniquenessConstraints> <userInfo> <entry
// key="OData.entitySet" value="QueueItems"/> </userInfo> </entity> <!-- A
// file of a queue item, and its durable record (GMRecord, JSON). Its
// stored properties are generated from the model
// (GMDownload+CoreDataProperties.h); its rules are here.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"
#import "GMRecord.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMMemberState) {
    GMMemberTodo,        // to fetch
    GMMemberKeep,        // present and verified identical: not fetched
    GMMemberDownloaded,  // every chunk in the partial, to read back
    GMMemberStaged,      // read back, finished in !Temp
    GMMemberPlaced,      // in its folder
    GMMemberFailed,
};

@interface GMDownload : GMEntity
// Its durable record (record, JSON), parsed: an empty one when there is
// none or it can't be read. Set, it is written back.
@property (nonatomic, strong) GMRecord *fileRecord;
// The file it fetches is f: the same name (folded), size and MD5.
- (BOOL)isSameFileAs:(GMGameFile *)f;
@end

NS_ASSUME_NONNULL_END

#import "GMDownload+CoreDataProperties.h"
