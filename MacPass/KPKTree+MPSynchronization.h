//
//  KPKTree+MPSynchronization.h
//  MacPass
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

#import <KeePassKit/KeePassKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface KPKTree (MPSynchronization)

/**
 Tells if synchronizing the other tree with the receiver would add something to the other tree.
 Only considers what synchronizing transfers and decides by the same dates. Everything else (e.g. access dates or
 encryption settings) is ignored, otherwise two computers would never agree on a common state and keep on saving.

 @param tree the tree the receiver was synchronized with
 @return YES if the receiver has nodes, history, deletions or metadata that are missing or older in the other tree
 */
- (BOOL)containsChangesMissingInTree:(KPKTree *)tree;

@end

NS_ASSUME_NONNULL_END
