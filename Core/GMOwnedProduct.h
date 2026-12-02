// GMOwnedProduct: a product id the account owns, from user/data/games:
// known once its games' details were refetched.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMOwnedProduct : GMEntity
@end

NS_ASSUME_NONNULL_END

#import "GMOwnedProduct+CoreDataProperties.h"
