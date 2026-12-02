// GMFileSet: What resolving it at the CDN found, trusted while GOG lists
// the same version and stated size. --> <attribute name="resolvedAt"
// optional="YES" attributeType="Date" usesScalarValueType="NO"/>
// <attribute name="resolvedVersion" optional="YES"
// attributeType="String"/> <attribute name="resolvedSize" optional="YES"
// attributeType="String"/> <attribute name="filename" optional="YES"
// attributeType="String"/> <attribute name="bytes" attributeType="Integer
// 64" defaultValueString="-1" usesScalarValueType="YES"/> <attribute
// name="md5" optional="YES" attributeType="String"/> <attribute
// name="chunkCount" attributeType="Integer 32" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="nameOnly"
// attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <attribute name="gone"
// attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <attribute name="resolveError"
// optional="YES" attributeType="String"/> <attribute name="built"
// optional="YES" attributeType="String"/> <!-- What the folder holds of it
// (scan). --> <attribute name="localStatus" attributeType="Integer 16"
// defaultValueString="0" usesScalarValueType="YES"/> <attribute
// name="localSize" attributeType="Integer 64" defaultValueString="-1"
// usesScalarValueType="YES"/> <attribute name="localModified"
// optional="YES" attributeType="Date" usesScalarValueType="NO"/>
// <attribute name="localFolder" optional="YES" attributeType="String"/>
// <attribute name="localSparse" attributeType="Boolean"
// defaultValueString="NO" usesScalarValueType="YES"/> <attribute
// name="localElsewhere" attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <attribute name="localListedElsewhere"
// attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <attribute name="partialIsDownload"
// attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <attribute name="partialHasState"
// attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <attribute name="partialValid"
// attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <attribute name="partialStarted"
// attributeType="Integer 32" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="partialVolume"
// attributeType="Integer 64" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="partialIndex"
// attributeType="Integer 64" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="partialChunks"
// attributeType="Integer 32" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="partialDone"
// attributeType="Integer 32" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="verifiedMD5" optional="YES"
// attributeType="String"/> <attribute name="verifiedAt" optional="YES"
// attributeType="Date" usesScalarValueType="NO"/> <!-- What it is to the
// user, under the settings' filter (GMView). --> <attribute
// name="verifiedSize" attributeType="Integer 64" defaultValueString="-1"
// usesScalarValueType="YES"/> <attribute name="verifiedModified"
// optional="YES" attributeType="Date" usesScalarValueType="NO"/>
// <attribute name="wanted" attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <attribute name="category"
// attributeType="Integer 16" defaultValueString="0"
// usesScalarValueType="YES"/> <attribute name="ignored"
// attributeType="Boolean" defaultValueString="NO"
// usesScalarValueType="YES"/> <relationship name="product" optional="YES"
// maxCount="1" deletionRule="Nullify" destinationEntity="Product"
// inverseName="files" inverseEntity="Product"/> <relationship name="set"
// optional="YES" maxCount="1" deletionRule="Nullify"
// destinationEntity="FileSet" inverseName="members"
// inverseEntity="FileSet"/> <relationship name="downloads" optional="YES"
// toMany="YES" deletionRule="Nullify" destinationEntity="Download"
// inverseName="file" inverseEntity="Download"/> <userInfo> <entry
// key="OData.entitySet" value="GameFiles"/> </userInfo> </entity> <!--
// Files that go together: an installer with its parts, a multi-part patch
// or extra, or one file. Its stored properties are generated from the
// model (GMFileSet+CoreDataProperties.h); its rules are here.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"
#import "GMGameFile.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMFileSet : GMEntity
// Its files, part by part.
@property (nonatomic, readonly) NSArray<GMGameFile *> *orderedMembers;
// Its key in Ignore: the game, and the set's.
@property (nonatomic, readonly) NSString *ignoreKey;
@end

NS_ASSUME_NONNULL_END

#import "GMFileSet+CoreDataProperties.h"
