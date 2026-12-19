#ifndef DK_TYPES_H
#define DK_TYPES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Exact DockBar barOrientation values observed in Dock.app (0x1000127f4, 0x10007fb3c):
// 0 = Bottom, 1 = Left, 2 = Right
typedef enum DKOrientation {
    DKOrientationBottom = 0,
    DKOrientationLeft   = 1,
    DKOrientationRight  = 2,
} DKOrientation;

// Minimize effects from DockMenus.plist (1030 Genie, 1031 Scale) + hidden Dock Suck effect (WASuckAnimation)
typedef enum DKMinimizeEffect {
    DKMinimizeEffectGenie = 0,
    DKMinimizeEffectScale = 1,
    DKMinimizeEffectSuck  = 2,
} DKMinimizeEffect;

// Tile categories mirroring Tile subclasses in Dock.app
typedef enum DKTileKind {
    DKTileKindApplication     = 0, // DOCKFileTile (app) / DOCKProcessTile (running)
    DKTileKindRecentApp       = 1, // Recent unpinned app between separators
    DKTileKindSeparator       = 2, // DOCKSeparatorTile (main apps | others, scale 0.45)
    DKTileKindRecentSeparator = 3, // DOCKSeparatorTile (pinned apps | recent apps, scale 0.45)
    DKTileKindFolder          = 4, // DOCKFolderTile / DOCKSmartFolderTile
    DKTileKindFile            = 5, // DOCKFileTile (document)
    DKTileKindURL             = 6, // DOCKURLTile
    DKTileKindMinimizedWindow = 7, // DOCKWindowTile
    DKTileKindSpacer          = 8, // DOCKSpacerTile (scale 1.0 or 0.5)
    DKTileKindTrash           = 9, // DOCKTrashTile
    DKTileKindMiniPlayer      = 10, // Inline Liquid Glass Now Playing Mini Player card
} DKTileKind;

// Exact DockMenus.plist showas / displayas / arrangement values
typedef enum DKStackShowAs {
    DKStackShowAsAutomatic = 0, // 6001
    DKStackShowAsFan       = 1, // 6002
    DKStackShowAsGrid      = 2, // 6003
    DKStackShowAsList      = 3, // 6004
} DKStackShowAs;

typedef enum DKStackDisplayAs {
    DKStackDisplayAsStack  = 0, // 7002
    DKStackDisplayAsFolder = 1, // 7001
} DKStackDisplayAs;

typedef enum DKStackSortBy {
    DKStackSortByName         = 1, // 3001
    DKStackSortByDateAdded    = 2, // 3002
    DKStackSortByDateModified = 3, // 3004
    DKStackSortByDateCreated  = 4, // 3003
    DKStackSortByKind         = 5, // 3006
} DKStackSortBy;


#ifdef __cplusplus
}
#endif
#endif // DK_TYPES_H
