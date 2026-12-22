//
//  KPKTree+MPSynchronization.m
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

#import "KPKTree+MPSynchronization.h"

/* Files store dates in seconds, dates of nodes edited since loading are more precise */
static NSTimeInterval MPStoredTime(NSDate *date) {
  return date ? floor(date.timeIntervalSinceReferenceDate) : -DBL_MAX;
}

static BOOL MPIsNewer(NSDate *date, NSDate *otherDate) {
  return MPStoredTime(date) > MPStoredTime(otherDate);
}

@implementation KPKTree (MPSynchronization)

- (BOOL)containsChangesMissingInTree:(KPKTree *)tree {
  NSMutableDictionary<NSUUID *, KPKNode *> *otherNodes = [[NSMutableDictionary alloc] init];
  for(KPKNode *node in [tree _allNodes]) {
    otherNodes[node.uuid] = node;
  }
  for(KPKNode *node in [self _allNodes]) {
    KPKNode *otherNode = otherNodes[node.uuid];
    if(!otherNode || [self _node:node hasChangesMissingInNode:otherNode]) {
      return YES;
    }
  }
  for(NSUUID *uuid in self.deletedObjects) {
    if(MPIsNewer(self.deletedObjects[uuid].deletionDate, tree.deletedObjects[uuid].deletionDate)) {
      return YES;
    }
  }
  return [self _metaDataHasChangesMissingInMetaData:tree.metaData];
}

- (NSArray<KPKNode *> *)_allNodes {
  if(!self.root) {
    return @[];
  }
  return [[@[self.root] arrayByAddingObjectsFromArray:self.allGroups] arrayByAddingObjectsFromArray:self.allEntries];
}

- (BOOL)_node:(KPKNode *)node hasChangesMissingInNode:(KPKNode *)otherNode {
  if(MPIsNewer(node.timeInfo.modificationDate, otherNode.timeInfo.modificationDate)) {
    return YES;
  }
  BOOL wasMoved = node.parent && ![node.parent.uuid isEqual:otherNode.parent.uuid];
  if(wasMoved && MPIsNewer(node.timeInfo.locationChanged, otherNode.timeInfo.locationChanged)) {
    return YES;
  }
  NSMutableSet<NSNumber *> *otherHistory = [[NSMutableSet alloc] init];
  for(KPKEntry *entry in otherNode.asEntry.history) {
    [otherHistory addObject:@(MPStoredTime(entry.timeInfo.modificationDate))];
  }
  for(KPKEntry *entry in node.asEntry.history) {
    if(![otherHistory containsObject:@(MPStoredTime(entry.timeInfo.modificationDate))]) {
      return YES;
    }
  }
  return NO;
}

- (BOOL)_metaDataHasChangesMissingInMetaData:(KPKMetaData *)otherMetaData {
  KPKMetaData *metaData = self.metaData;
  if(MPIsNewer(metaData.databaseNameChanged, otherMetaData.databaseNameChanged) ||
     MPIsNewer(metaData.databaseDescriptionChanged, otherMetaData.databaseDescriptionChanged) ||
     MPIsNewer(metaData.defaultUserNameChanged, otherMetaData.defaultUserNameChanged) ||
     MPIsNewer(metaData.trashChanged, otherMetaData.trashChanged) ||
     MPIsNewer(metaData.entryTemplatesGroupChanged, otherMetaData.entryTemplatesGroupChanged)) {
    return YES;
  }
  for(NSString *key in metaData.customData) {
    KPKModifiedString *otherString = otherMetaData.customData[key];
    if(!otherString || MPIsNewer(metaData.customData[key].modificationDate, otherString.modificationDate)) {
      return YES;
    }
  }
  for(NSString *key in metaData.customPublicData) {
    if(!otherMetaData.customPublicData[key]) {
      return YES;
    }
  }
  NSMutableDictionary<NSUUID *, KPKIcon *> *otherIcons = [[NSMutableDictionary alloc] init];
  for(KPKIcon *icon in otherMetaData.customIcons) {
    otherIcons[icon.uuid] = icon;
  }
  for(KPKIcon *icon in metaData.customIcons) {
    KPKIcon *otherIcon = otherIcons[icon.uuid];
    if(!otherIcon || MPIsNewer(icon.modificationDate, otherIcon.modificationDate)) {
      return YES;
    }
  }
  return NO;
}

@end
