// GMOwnedProduct: A product id the account owns, from user/data/games:
// known once its games' details were refetched. Its stored properties are
// generated from the model (GMOwnedProduct+CoreDataProperties.h); its
// rules are here.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMOwnedProduct : GMEntity
@end

NS_ASSUME_NONNULL_END

#import "GMOwnedProduct+CoreDataProperties.h"
