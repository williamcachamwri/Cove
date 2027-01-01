#import "DKDockBarController+Private.h"
#import <string.h>

@implementation DKDockBarController (Interaction)

#pragma mark - Shared Bezel HUD Interaction (Fused Dock Ear & Standalone Capsule)

- (BOOL)performBezelHUDActionOrScrubMouseDownAtLocalPoint:(CGPoint)hudLocal
                                                  inLayer:(DKBezelHUDLayer *)layer
                                             isStandalone:(BOOL)isStandalone {
    if (!layer) return NO;
    if ([layer containsActionPillLocalPoint:hudLocal]) {
        DKSystemHUDKind kind = layer.currentKind;
        if (kind == DKSystemHUDKindMicActivity) {
            [self.systemHUDMonitor toggleInputMicMute];
        } else if (kind == DKSystemHUDKindDownloadActivity && layer.currentActionFileURL != nil) {
            NSURL *fileURL = layer.currentActionFileURL;
            [self.dropShelfController addFileURLs:@[fileURL]];
            [self.bezelHUDDismissTimer invalidate];
            self.bezelHUDDismissTimer = nil;
            [self reconcileLiveBezelActivityAfterTransient];
        }
        [self wakeupAnimationLoop];
        return YES;
    }
    if ([layer containsProgressBarLocalPoint:hudLocal]) {
        if (isStandalone) {
            self.scrubbingStandaloneBezelHUD = YES;
        } else {
            self.scrubbingBezelHUD = YES;
        }
        [layer trackBarAtLocalPoint:hudLocal dragging:YES];
        [self.bezelHUDDismissTimer invalidate];
        self.bezelHUDDismissTimer = nil;
        float frac = [layer progressFractionAtLocalPoint:hudLocal];
        DKSystemHUDKind kind = layer.currentKind;
        if (kind == DKSystemHUDKindVolume) [self.systemHUDMonitor setVolumeLevel:frac];
        else if (kind == DKSystemHUDKindBrightness) [self.systemHUDMonitor setBrightnessLevel:frac];
        else [self.systemHUDMonitor setKeyboardBacklightLevel:frac];
        [self wakeupAnimationLoop];
        return YES;
    }
    return NO;
}

- (void)applyBezelHUDScrubDragAtLocalPoint:(CGPoint)hudLocal inLayer:(DKBezelHUDLayer *)layer {
    if (!layer || ![layer hasInteractiveControl] || CGRectIsEmpty(layer.progressTrackFrame)) return;
    [layer trackBarAtLocalPoint:hudLocal dragging:YES];
    float frac = [layer progressFractionAtLocalPoint:hudLocal];
    DKSystemHUDKind kind = layer.currentKind;
    if (kind == DKSystemHUDKindVolume) [self.systemHUDMonitor setVolumeLevel:frac];
    else if (kind == DKSystemHUDKindBrightness) [self.systemHUDMonitor setBrightnessLevel:frac];
    else [self.systemHUDMonitor setKeyboardBacklightLevel:frac];
    [self wakeupAnimationLoop];
}

- (void)standaloneBezelMouseMovedAtLocalPoint:(NSPoint)localPt screenPoint:(NSPoint)screenPt {
    (void)screenPt;
    if (!self.bezelStandaloneHUDLayer || self.bezelHUDSpringPos <= 0.05) return;
    BOOL wasInside = self.pointerInsideStandaloneBezelHUD;
    self.pointerInsideStandaloneBezelHUD = YES;
    if (self.showingTransientBezelEvent) {
        [self.bezelHUDDismissTimer invalidate];
        self.bezelHUDDismissTimer = nil;
    }
    CGPoint hudLocal = CGPointMake(localPt.x - self.bezelStandaloneHUDLocalFrame.origin.x,
                                   localPt.y - self.bezelStandaloneHUDLocalFrame.origin.y);
    BOOL overBar = [self.bezelStandaloneHUDLayer containsProgressBarLocalPoint:hudLocal];
    BOOL overAction = [self.bezelStandaloneHUDLayer containsActionPillLocalPoint:hudLocal];
    BOOL wasOverBar = self.bezelStandaloneHUDLayer.barInteractiveActive;
    [self.bezelStandaloneHUDLayer trackBarAtLocalPoint:hudLocal dragging:NO];
    self.bezelStandaloneHUDLayer.actionPillHovered = overAction;
    if (overBar || overAction) {
        [NSCursor.pointingHandCursor set];
    } else if (wasInside) {
        [NSCursor.arrowCursor set];
    }
    if (!wasInside || overBar || wasOverBar || self.bezelFullscreenCompactAmount > 0.01) {
        [self wakeupAnimationLoop];
    }
}

- (void)standaloneBezelMouseExited {
    if (!self.pointerInsideStandaloneBezelHUD) return;
    self.pointerInsideStandaloneBezelHUD = NO;
    self.bezelStandaloneHUDLayer.barInteractiveActive = NO;
    self.bezelStandaloneHUDLayer.actionPillHovered = NO;
    [NSCursor.arrowCursor set];
    if (self.showingTransientBezelEvent && self.bezelHUDTarget > 0.5 &&
        !self.scrubbingStandaloneBezelHUD && !self.bezelHUDDismissTimer) {
        [self scheduleBezelHUDDismissAfterDelay:0.95];
    } else if (self.fullscreenActive && !self.showingTransientBezelEvent && [self highestPriorityLiveBezelEvent] != nil) {
        self.bezelLiveActivityAmbientStartSec = CACurrentMediaTime();
        [self scheduleFullscreenBezelCompactionTimerIfNeeded];
    }
    [self wakeupAnimationLoop];
}

- (void)standaloneBezelMouseDown:(NSEvent *)event {
    if (!self.bezelStandaloneHUDLayer || self.bezelHUDSpringPos <= 0.05) return;
    NSPoint localPt = event.locationInWindow;
    CGPoint hudLocal = CGPointMake(localPt.x - self.bezelStandaloneHUDLocalFrame.origin.x,
                                   localPt.y - self.bezelStandaloneHUDLocalFrame.origin.y);
    [self performBezelHUDActionOrScrubMouseDownAtLocalPoint:hudLocal
                                                    inLayer:self.bezelStandaloneHUDLayer
                                               isStandalone:YES];
}

- (void)standaloneBezelMouseDragged:(NSEvent *)event {
    if (!self.scrubbingStandaloneBezelHUD || !self.bezelStandaloneHUDLayer) return;
    NSPoint localPt = event.locationInWindow;
    CGPoint hudLocal = CGPointMake(localPt.x - self.bezelStandaloneHUDLocalFrame.origin.x,
                                   localPt.y - self.bezelStandaloneHUDLocalFrame.origin.y);
    [self applyBezelHUDScrubDragAtLocalPoint:hudLocal inLayer:self.bezelStandaloneHUDLayer];
}

- (void)standaloneBezelMouseUp:(NSEvent *)event {
    if (!self.scrubbingStandaloneBezelHUD) return;
    self.scrubbingStandaloneBezelHUD = NO;
    [self.bezelStandaloneHUDLayer trackBarAtLocalPoint:CGPointMake(event.locationInWindow.x - self.bezelStandaloneHUDLocalFrame.origin.x,
        event.locationInWindow.y - self.bezelStandaloneHUDLocalFrame.origin.y) dragging:NO];
    if (self.showingTransientBezelEvent) {
        [self scheduleBezelHUDDismissAfterDelay:MAX(0.8, self.bezelHUDDismissDelay)];
    }
    [self wakeupAnimationLoop];
}

#pragma mark - DKDockHostViewDelegate (Mouse, Drag Reorder, Resize, External DnD)

- (void)updateThemeScenePointerAtScreenPoint:(NSPoint)screenPt active:(BOOL)active {
    DKGlassFloorView *floor = self.floorView;
    if (!floor || !self.dockWindow || self.model.preferences.dockFinish == DKDockFinishGlass) return;
    NSPoint windowPt = [self.dockWindow convertPointFromScreen:screenPt];
    NSPoint local = [floor convertPoint:windowPt fromView:nil];
    NSRect reach = floor.bounds;
    if (floor.finishOrientation == DKOrientationBottom) {
        reach.origin.y -= 4;
        reach.size.height += 74;
    } else {
        reach.origin.x -= floor.finishOrientation == DKOrientationLeft ? 4 : 70;
        reach.size.width += 74;
    }
    BOOL inside = active && self.draggedTile == nil && self.draggedWidgetPill == DKDraggedWidgetPillNone &&
                  !self.draggingSeparatorResize && NSPointInRect(local, reach);
    [floor updateScenePointer:local active:inside];
}

- (void)dockViewMouseMovedAtScreenPoint:(NSPoint)screenPt {
    [self updateThemeScenePointerAtScreenPoint:screenPt active:YES];
    if (self.draggedTile != nil || self.draggedWidgetPill != DKDraggedWidgetPillNone || self.draggingSeparatorResize) {
        return;
    }
    if (self.dontAcceptMouseEnterExit && self.keyboardFocusActive) {
        // The global monitor already wrote this event into lastScreenMouse.
        NSPoint start = self.pointerAtKeyboardFocus;
        if (hypot(screenPt.x - start.x, screenPt.y - start.y) < 12.0) {
            return;
        }
        [self clearKeyboardFocus];
    }
    [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
    if (self.isMagnificationFrozen) {
        return;
    }
    self.handlingMouseMove = YES;
    self.lastScreenMouse = screenPt;
    NSPoint localPt = [self.dockWindow convertPointFromScreen:screenPt];

    BOOL inFloor = [self isLocalPointInFloor:localPt];
    BOOL inBezelHUD = (self.bezelHUDSpringPos > 0.35 &&
                       !CGRectIsEmpty(self.bezelHUDCurrentFrame) &&
                       CGRectContainsPoint(self.bezelHUDCurrentFrame, localPt));
    if (inBezelHUD) {
        self.pointerInsideBezelHUD = YES;
        if (self.showingTransientBezelEvent) {
            [self.bezelHUDDismissTimer invalidate];
            self.bezelHUDDismissTimer = nil;
        }
        [self stopFishing];
        [self.labelWindow hideTooltip];
        CGPoint hudLocal = CGPointMake(localPt.x - self.bezelHUDCurrentFrame.origin.x,
                                       localPt.y - self.bezelHUDCurrentFrame.origin.y);
        BOOL overBar = [self.bezelHUDLayer containsProgressBarLocalPoint:hudLocal];
        BOOL overAction = [self.bezelHUDLayer containsActionPillLocalPoint:hudLocal];
        [self.bezelHUDLayer trackBarAtLocalPoint:hudLocal dragging:NO];
        self.bezelHUDLayer.actionPillHovered = overAction;
        if (overBar || overAction) {
            [NSCursor.pointingHandCursor set];
        } else {
            [NSCursor.arrowCursor set];
        }
        [self wakeupAnimationLoop];
        self.handlingMouseMove = NO;
        return;
    } else if (self.pointerInsideBezelHUD) {
        self.pointerInsideBezelHUD = NO;
        self.bezelHUDLayer.barInteractiveActive = NO;
        self.bezelHUDLayer.actionPillHovered = NO;
        if (self.showingTransientBezelEvent && self.bezelHUDTarget > 0.5 && !self.scrubbingBezelHUD && !self.bezelHUDDismissTimer) {
            [self scheduleBezelHUDDismissAfterDelay:0.95];
        }
        [self wakeupAnimationLoop];
    }

    BOOL inMiniPlayer = (self.miniPlayerSpringPos > 0.35 && NSPointInRect(localPt, self.miniPlayerCurrentFrame));
    BOOL inMessagesPill = (!inMiniPlayer && self.messagesPillSpringPos > 0.35 &&
                           !CGRectIsEmpty(self.messagesPillLayer.frame) &&
                           CGRectContainsPoint(self.messagesPillLayer.frame, localPt));
    BOOL inCalendarPill = (!inMiniPlayer && !inMessagesPill && self.calendarPillSpringPos > 0.35 &&
                           !CGRectIsEmpty(self.calendarPillLayer.frame) &&
                           CGRectContainsPoint(self.calendarPillLayer.frame, localPt));
    BOOL inCalendarPillContent = NO;
    if (inCalendarPill) {
        CGPoint calLocal = CGPointMake(localPt.x - self.calendarPillLayer.frame.origin.x,
                                       localPt.y - self.calendarPillLayer.frame.origin.y);
        inCalendarPillContent = [self.calendarPillLayer containsContentHitLocalPoint:calLocal];
        self.pointerInsideCalendarPill = YES;
        [self stopFishing];
    } else if (self.pointerInsideCalendarPill) {
        self.pointerInsideCalendarPill = NO;
        if (inFloor && !inMiniPlayer && !inMessagesPill) {
            [self startFishing];
        }
    }
    self.calendarPillLayer.hovered = inCalendarPillContent;
    BOOL optionHeldNow = (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0;
    self.calendarPillLayer.temporarilyUnmasked = (inCalendarPillContent && optionHeldNow);

    BOOL inWeatherPill = (!inMiniPlayer && !inMessagesPill && !inCalendarPill && self.weatherPillSpringPos > 0.35 &&
                          !CGRectIsEmpty(self.weatherPillLayer.frame) &&
                          CGRectContainsPoint(self.weatherPillLayer.frame, localPt));
    BOOL inWeatherPillContent = NO;
    if (inWeatherPill) {
        CGPoint wLocal = CGPointMake(localPt.x - self.weatherPillLayer.frame.origin.x,
                                     localPt.y - self.weatherPillLayer.frame.origin.y);
        inWeatherPillContent = [self.weatherPillLayer containsContentHitLocalPoint:wLocal];
        self.pointerInsideWeatherPill = YES;
        [self stopFishing];
    } else if (self.pointerInsideWeatherPill) {
        self.pointerInsideWeatherPill = NO;
        if (inFloor && !inMiniPlayer && !inMessagesPill && !inCalendarPill) {
            [self startFishing];
        }
    }
    self.weatherPillLayer.hovered = inWeatherPillContent;

    NSInteger msgAvatarIdx = -1;
    if (inMessagesPill) {
        CGPoint pillLocal = CGPointMake(localPt.x - self.messagesPillLayer.frame.origin.x,
                                        localPt.y - self.messagesPillLayer.frame.origin.y);
        msgAvatarIdx = [self.messagesPillLayer avatarIndexAtLocalPoint:pillLocal];
        self.pointerInsideMessagesPill = YES;
        // Calm fisheye over the expanded Messages pill (matching Mini Player behavior) so circular avatars
        // and captions never collide or jump under the cursor!
        [self stopFishing];
    } else if (self.pointerInsideMessagesPill) {
        self.pointerInsideMessagesPill = NO;
        if (inFloor && !inMiniPlayer && !inCalendarPill && !inWeatherPill) {
            [self startFishing];
        }
    }
    self.hoveredMessagesAvatarIndex = msgAvatarIdx;
    self.messagesPillLayer.hoveredAvatarIndex = msgAvatarIdx;
    DKTile *hit = (inMiniPlayer || msgAvatarIdx >= 0 || inCalendarPillContent || inWeatherPillContent) ? nil : [self tileAtLocalPoint:localPt];

    if (inMiniPlayer) {
        self.pointerInsideMiniPlayer = YES;
        [self.miniPlayerHideTimer invalidate];
        self.miniPlayerHideTimer = nil;
        // Calm fisheye smoothly while pointer is inside the Mini Player so ⏮ ⏸ ⏭ stay rock-steady under the cursor
        [self stopFishing];
        if (self.model.preferences.orientation == DKOrientationBottom) {
            [self.labelWindow hideTooltip];
        }
        CGPoint mpLocal = CGPointMake(localPt.x - self.miniPlayerCurrentFrame.origin.x,
                                      localPt.y - self.miniPlayerCurrentFrame.origin.y);
        DKMiniPlayerHitRegion reg = [self.miniPlayerLayer hitRegionAtLocalPoint:mpLocal];
        self.miniPlayerLayer.hoveredRegion = reg;
        if (reg == DKMiniPlayerHitPrevious || reg == DKMiniPlayerHitPlayPause || reg == DKMiniPlayerHitNext || reg == DKMiniPlayerHitLike || reg == DKMiniPlayerHitProgressBar) {
            [NSCursor.pointingHandCursor set];
        } else {
            [NSCursor.arrowCursor set];
        }
    } else if (self.pointerInsideMiniPlayer) {
        self.pointerInsideMiniPlayer = NO;
        self.miniPlayerLayer.hoveredRegion = DKMiniPlayerHitNone;
        if (inFloor || hit != nil) {
            [self startFishing];
        }
        // Only hide after pointer leaves if there is genuinely no active media item left
        if (self.miniPlayerTarget > 0.5 &&
            (!self.nowPlayingMonitor.currentSnapshot || !self.nowPlayingMonitor.currentSnapshot.hasVisibleMetadata) &&
            !self.miniPlayerHideTimer) {
            [self scheduleMiniPlayerHideAfterDelay:MAX(0.25, self.miniPlayerEmptyGraceDelay * 0.5)];
        }
    }

    if (inFloor || hit != nil || inMiniPlayer || msgAvatarIdx >= 0 || inCalendarPillContent || inWeatherPillContent) {
        if (!self.pointerInsideDock) {
            self.pointerInsideDock = YES;
            if (!inMiniPlayer && !inMessagesPill && !inCalendarPill && !inWeatherPill) {
                [self startFishing];
            }
        }
        if (!inMiniPlayer) {
            if (msgAvatarIdx >= 0 || inCalendarPillContent || inWeatherPillContent) {
                [NSCursor.pointingHandCursor set];
            } else if (hit && (hit.kind == DKTileKindSeparator || hit.kind == DKTileKindRecentSeparator)) {
                if (self.model.preferences.orientation == DKOrientationBottom) {
                    [NSCursor.resizeUpDownCursor set];
                } else {
                    [NSCursor.resizeLeftRightCursor set];
                }
            } else {
                [NSCursor.arrowCursor set];
            }
        }

        DKTile *labelTile = (hit && hit.kind != DKTileKindSeparator && hit.kind != DKTileKindRecentSeparator && hit.kind != DKTileKindSpacer) ? hit : nil;
        BOOL tileChanged = (labelTile != self.hoveredTile);
        if (tileChanged) {
            self.hoveredTile = labelTile;
            [self.hoverPreviewDwellTimer invalidate];
            self.hoverPreviewDwellTimer = nil;
            [self.stackHoverDwellTimer invalidate];
            self.stackHoverDwellTimer = nil;
            [self.calendarPeekDwellTimer invalidate];
            self.calendarPeekDwellTimer = nil;
            [self.weatherPeekDwellTimer invalidate];
            self.weatherPeekDwellTimer = nil;

            if (!labelTile && !inMiniPlayer && msgAvatarIdx < 0) {
                [self.labelWindow hideTooltip];
            }

            if (labelTile && [self isCalendarTile:labelTile]) {
                if (self.windowPreviewController.isVisible) {
                    [self.windowPreviewController dismissAnimated:YES];
                }
                if (self.weatherPeekController.isVisible) {
                    [self scheduleWeatherPeekDismiss];
                }
                if (self.stackController.isExpanded && self.stackController.openedByHover) {
                    [self scheduleHoverStackDismiss];
                }
                [self scheduleCalendarPeekForTile:labelTile];
            } else if (labelTile && [self isWeatherTile:labelTile]) {
                if (self.windowPreviewController.isVisible) {
                    [self.windowPreviewController dismissAnimated:YES];
                }
                if (self.calendarPeekController.isVisible) {
                    [self scheduleCalendarPeekDismiss];
                }
                if (self.stackController.isExpanded && self.stackController.openedByHover) {
                    [self scheduleHoverStackDismiss];
                }
                [self scheduleWeatherPeekForTile:labelTile];
            } else if (labelTile && labelTile.kind == DKTileKindApplication && labelTile.running && labelTile.processPID > 0) {
                if (self.calendarPeekController.isVisible) {
                    [self scheduleCalendarPeekDismiss];
                }
                if (self.weatherPeekController.isVisible) {
                    [self scheduleWeatherPeekDismiss];
                }
                [self scheduleHoverPreviewForTile:labelTile];
                if (self.stackController.isExpanded && self.stackController.openedByHover) {
                    [self scheduleHoverStackDismiss];
                }
            } else if (labelTile && labelTile.kind == DKTileKindFolder && labelTile.path.length > 0) {
                if (self.windowPreviewController.isVisible) {
                    [self.windowPreviewController dismissAnimated:YES];
                }
                if (self.calendarPeekController.isVisible) {
                    [self scheduleCalendarPeekDismiss];
                }
                if (self.weatherPeekController.isVisible) {
                    [self scheduleWeatherPeekDismiss];
                }
                [self scheduleHoverStackForTile:labelTile];
            } else if (labelTile && labelTile.kind == DKTileKindAppGroup) {
                // Immediately dismiss lingering hover overlays from adjacent tiles so the
                // App Group's custom name appears right away in Cove's Liquid Glass tooltip.
                [self.hoverPreviewDismissTimer invalidate];
                self.hoverPreviewDismissTimer = nil;
                [self.calendarPeekDismissTimer invalidate];
                self.calendarPeekDismissTimer = nil;
                [self.weatherPeekDismissTimer invalidate];
                self.weatherPeekDismissTimer = nil;
                [self.stackHoverDismissTimer invalidate];
                self.stackHoverDismissTimer = nil;
                if (self.windowPreviewController.isVisible) {
                    [self.windowPreviewController dismissAnimated:NO];
                }
                if (self.calendarPeekController.isVisible) {
                    [self.calendarPeekController dismissAnimated:NO];
                }
                if (self.weatherPeekController.isVisible) {
                    [self.weatherPeekController dismissAnimated:NO];
                }
                if (self.stackController.isExpanded && self.stackController.openedByHover) {
                    [self.stackController dismissAnimated:NO];
                }
            } else {
                if (self.windowPreviewController.isVisible) {
                    [self scheduleHoverPreviewDismiss];
                }
                if (self.calendarPeekController.isVisible) {
                    [self scheduleCalendarPeekDismiss];
                }
                if (self.weatherPeekController.isVisible) {
                    [self scheduleWeatherPeekDismiss];
                }
                if (self.stackController.isExpanded && self.stackController.openedByHover) {
                    [self scheduleHoverStackDismiss];
                }
            }
        }
        // Keep entry/tooltip changes immediate. Coalesce high-rate mouse
        // samples within a tile to the next display frame, using the last point.
        if (!tileChanged && labelTile && self.displayLink && !self.systemAsleepOrLocked) {
            [self wakeupAnimationLoop];
        } else {
            [self relayoutImmediate];
        }
    } else if (self.pointerInsideDock) {
        [self dockViewMouseExited];
    }
    self.handlingMouseMove = NO;
}

- (void)dockViewMouseExited {
    [self updateThemeScenePointerAtScreenPoint:NSEvent.mouseLocation active:NO];
    [self syncDockWindowMouseCaptureForScreenPoint:NSEvent.mouseLocation];
    if (self.isMagnificationFrozen || self.draggedTile || self.draggedWidgetPill != DKDraggedWidgetPillNone || self.draggingSeparatorResize) return;
    self.pointerInsideDock = NO;
    if (self.reflectionLayer && !self.reflectionLayer.hidden) [self wakeupAnimationLoop];
    self.pointerInsideMessagesPill = NO;
    self.pointerInsideCalendarPill = NO;
    self.calendarPillLayer.hovered = NO;
    self.calendarPillLayer.temporarilyUnmasked = NO;
    self.pointerInsideWeatherPill = NO;
    self.weatherPillLayer.hovered = NO;
    if (self.pointerInsideBezelHUD) {
        self.pointerInsideBezelHUD = NO;
        self.bezelHUDLayer.barInteractiveActive = NO;
        self.bezelHUDLayer.actionPillHovered = NO;
        if (self.showingTransientBezelEvent && self.bezelHUDTarget > 0.5 && !self.scrubbingBezelHUD && !self.bezelHUDDismissTimer) {
            [self scheduleBezelHUDDismissAfterDelay:0.95];
        }
    }
    self.hoveredMessagesAvatarIndex = -1;
    self.messagesPillLayer.hoveredAvatarIndex = -1;
    if (self.pointerInsideMiniPlayer) {
        self.pointerInsideMiniPlayer = NO;
        self.miniPlayerLayer.hoveredRegion = DKMiniPlayerHitNone;
        if (self.miniPlayerTarget > 0.5 &&
            (!self.nowPlayingMonitor.currentSnapshot || !self.nowPlayingMonitor.currentSnapshot.playing)) {
            [self scheduleMiniPlayerHideAfterDelay:0.9];
        }
    }
    self.hoveredTile = nil;
    [self.hoverPreviewDwellTimer invalidate];
    self.hoverPreviewDwellTimer = nil;
    [self.stackHoverDwellTimer invalidate];
    self.stackHoverDwellTimer = nil;
    [self.calendarPeekDwellTimer invalidate];
    self.calendarPeekDwellTimer = nil;
    [self.weatherPeekDwellTimer invalidate];
    self.weatherPeekDwellTimer = nil;
    if (self.windowPreviewController.isVisible) {
        [self scheduleHoverPreviewDismiss];
    }
    if (self.calendarPeekController.isVisible) {
        [self scheduleCalendarPeekDismiss];
    }
    if (self.weatherPeekController.isVisible) {
        [self scheduleWeatherPeekDismiss];
    }
    if (self.stackController.isExpanded && self.stackController.openedByHover) {
        [self scheduleHoverStackDismiss];
    }
    [NSCursor.arrowCursor set];
    [self.labelWindow hideTooltip];
    [self stopFishing];
}

- (NSTimeInterval)menuPopupInterval {
    // Exact Dock.app DockBarMouseEventHandler._menuPopupInterval (0x100083790):
    // reads @"popup-delay", defaulting to 0.50 seconds (500ms).
    id custom = [NSUserDefaults.standardUserDefaults objectForKey:@"popup-delay"];
    if ([custom respondsToSelector:@selector(doubleValue)]) {
        double v = [custom doubleValue];
        if (v > 0.05 && v < 5.0) return v;
    }
    return 0.50;
}

- (BOOL)hasPendingLongPressMenuTimer {
    return (self.longPressMenuTimer != nil && self.longPressMenuTimer.isValid);
}

- (void)cancelLongPressMenuTimer {
    [self.longPressMenuTimer invalidate];
    self.longPressMenuTimer = nil;
}

- (void)presentContextMenuForTile:(nullable DKTile *)hit
                     inMiniPlayer:(BOOL)inMiniPlayer
                    atScreenPoint:(NSPoint)screenPt
                         localPt:(NSPoint)localPt
                    fallbackEvent:(nullable NSEvent *)event {
    [self presentContextMenuForTile:hit
                       inMiniPlayer:inMiniPlayer
                      atScreenPoint:screenPt
                           localPt:localPt
                      fallbackEvent:event
         includeHiddenNativeActions:NO];
}

- (void)presentContextMenuForTile:(nullable DKTile *)hit
                     inMiniPlayer:(BOOL)inMiniPlayer
                    atScreenPoint:(NSPoint)screenPt
                         localPt:(NSPoint)localPt
                    fallbackEvent:(nullable NSEvent *)event
       includeHiddenNativeActions:(BOOL)includeHidden {
    // Freeze magnification animation, fishCenter, hover & autohide right where they are
    // (mirrors -[Tile showMenu:fromKeyboard:options:] @ 0x10002fd2c + DockBar.menuTile).
    [self beginContextMenuFreezeForTile:hit atScreenPoint:screenPt];

    NSMenu *menu = inMiniPlayer
        ? [self contextMenuForMiniPlayer]
        : (hit ? [self.actions contextMenuForTile:hit includeHiddenNativeActions:includeHidden] : [self.actions dockSettingsMenu]);
    menu.delegate = self;
    [menu update];

    NSRect anchorRect = inMiniPlayer
        ? self.miniPlayerCurrentFrame
        : ((hit && !NSIsEmptyRect(hit.currentFrame))
            ? hit.currentFrame
            : NSMakeRect(localPt.x - 18.0, localPt.y - 18.0, 36.0, 36.0));
    [self presentMenu:menu relativeToAnchorRect:anchorRect fallbackEvent:event];

    // Guarantees unfreeze immediately upon dismissal even if NSMenu skips menuDidClose:
    [self endContextMenuFreeze];
}

- (void)dockViewMouseDown:(NSEvent *)event {
    if (self.keyboardFocusActive) [self clearKeyboardFocus];
    [self cancelLongPressMenuTimer];
    self.longPressMenuOpened = NO;
    self.mouseDownEvent = nil;

    // Control + Click opens the same context menu and freezes the Dock just like two-finger tap/click
    if ((event.modifierFlags & NSEventModifierFlagControl) != 0) {
        [self dockViewRightMouseDown:event];
        return;
    }
    NSPoint localPt = event.locationInWindow;
    NSPoint screenPt = [self.dockWindow convertPointToScreen:localPt];
    self.mouseDownScreenPt = screenPt;

    // Interactive Bezel HUD capsule: clickable action pills (Mic Mute / Download -> Drop Shelf) + hardware scrubbers
    if (self.bezelHUDSpringPos > 0.35 &&
        !CGRectIsEmpty(self.bezelHUDCurrentFrame) &&
        CGRectContainsPoint(self.bezelHUDCurrentFrame, localPt)) {
        CGPoint hudLocal = CGPointMake(localPt.x - self.bezelHUDCurrentFrame.origin.x,
                                       localPt.y - self.bezelHUDCurrentFrame.origin.y);
        [self performBezelHUDActionOrScrubMouseDownAtLocalPoint:hudLocal
                                                        inLayer:self.bezelHUDLayer
                                                   isStandalone:NO];
        return;
    }

    // Interactive Mini Player controls (Previous / Play-Pause / Next / Like / Artwork click -> open app)
    if (self.miniPlayerSpringPos > 0.35 && NSPointInRect(localPt, self.miniPlayerCurrentFrame)) {
        CGPoint mpLocal = CGPointMake(localPt.x - self.miniPlayerCurrentFrame.origin.x,
                                      localPt.y - self.miniPlayerCurrentFrame.origin.y);
        DKMiniPlayerHitRegion reg = [self.miniPlayerLayer hitRegionAtLocalPoint:mpLocal];
        self.miniPlayerPressedRegion = reg;
        self.miniPlayerLayer.pressedRegion = reg;
        return;
    }

    // Interactive Messages unread contact avatars (click opens thread; drag >= 6pt reorders Messages pill anywhere on Dock)
    if (self.messagesPillSpringPos > 0.35 && !CGRectIsEmpty(self.messagesPillLayer.frame) &&
        CGRectContainsPoint(self.messagesPillLayer.frame, localPt)) {
        CGPoint pillLocal = CGPointMake(localPt.x - self.messagesPillLayer.frame.origin.x,
                                        localPt.y - self.messagesPillLayer.frame.origin.y);
        NSInteger avIdx = [self.messagesPillLayer avatarIndexAtLocalPoint:pillLocal];
        if (avIdx >= 0) {
            self.pressedMessagesAvatarIndex = avIdx;
            self.messagesPillLayer.pressedAvatarIndex = avIdx;
            return;
        }
        // Pressing on standalone Messages icon or empty glass area of Messages pill prepares click/drag
        DKTile *msgTile = [self.model tileForBundleIdentifier:@"com.apple.MobileSMS"];
        if (self.messagesPillLayer.standaloneMode || !msgTile || !NSPointInRect(localPt, msgTile.currentFrame)) {
            self.messagesPillBodyPressed = YES;
            return;
        }
    }

    // Interactive Inline Calendar capsule content or standalone icon region
    if (self.calendarPillSpringPos > 0.35 && !CGRectIsEmpty(self.calendarPillLayer.frame) &&
        CGRectContainsPoint(self.calendarPillLayer.frame, localPt)) {
        CGPoint calLocal = CGPointMake(localPt.x - self.calendarPillLayer.frame.origin.x,
                                       localPt.y - self.calendarPillLayer.frame.origin.y);
        if ([self.calendarPillLayer containsContentHitLocalPoint:calLocal] ||
            [self.calendarPillLayer containsIconHitLocalPoint:calLocal]) {
            self.calendarPillPressed = YES;
            self.calendarPillLayer.pressed = YES;
            return;
        }
    }

    // Interactive Inline Weather capsule content region (click toggles 1:1 Liquid Glass forecast popover)
    if (self.weatherPillSpringPos > 0.35 && !CGRectIsEmpty(self.weatherPillLayer.frame) &&
        CGRectContainsPoint(self.weatherPillLayer.frame, localPt)) {
        CGPoint wLocal = CGPointMake(localPt.x - self.weatherPillLayer.frame.origin.x,
                                     localPt.y - self.weatherPillLayer.frame.origin.y);
        if ([self.weatherPillLayer containsContentHitLocalPoint:wLocal]) {
            self.weatherPillPressed = YES;
            self.weatherPillLayer.pressed = YES;
            return;
        }
    }

    DKTile *hit = [self tileAtLocalPoint:localPt];
    if (!hit) return;

    if (hit.kind == DKTileKindSeparator || hit.kind == DKTileKindRecentSeparator) {
        self.draggingSeparatorResize = YES;
        // Exact Dock 15/26/27 _handleResizeDockEvent:type: (0x1000831d8): seed drag from
        // actual currently-rendered tile size (NOT stale desiredTileSize when screen-squeezed),
        // stop magnification fishing, and hide tooltips.
        float renderedBase = self.lastLayout.tileSize - 2.0f * self.lastLayout.insets.tileInset;
        self.resizeStartTileSize = (renderedBase >= DK_TILE_SIZE_MIN) ? renderedBase : self.model.preferences.tileSize;
        [self stopFishing];
        [self.labelWindow hideTooltip];
        return;
    }

    self.pressedTile = hit;
    if (self.model.preferences.glassRipple) [self wakeupAnimationLoop];
    self.mouseDownEvent = event;
    [self cancelHoverOverlayTimers];
    if (self.windowPreviewController.isVisible) {
        [self.windowPreviewController dismissAnimated:NO];
    }
    if (self.calendarPeekController.isVisible) {
        [self.calendarPeekController dismissAnimated:NO];
    }
    if (self.weatherPeekController.isVisible) {
        [self.weatherPeekController dismissAnimated:NO];
    }
    [hit.layer setPressedDimmed:YES animated:YES];
    if (hit.identifier) self.iconGlassViews[hit.identifier].appIconPressed = YES;
    if (self.model.preferences.enablePressScale) {
        [hit beginPressScaleAtMs:CACurrentMediaTime() * 1000.0];
        [self wakeupAnimationLoop];
    }

    // Exact Dock.app 1:1 press-and-hold (popup-delay = 0.50s) opens the speech-bubble context menu!
    if (hit.kind != DKTileKindSpacer) {
        __weak typeof(self) weakSelf = self;
        __weak DKTile *weakTile = hit;
        NSPoint downLocal = localPt;
        NSPoint downScreen = screenPt;
        self.longPressMenuTimer = [NSTimer scheduledTimerWithTimeInterval:[self menuPopupInterval]
                                                                  repeats:NO
                                                                    block:^(NSTimer * _Nonnull timer) {
            (void)timer;
            __strong typeof(weakSelf) s = weakSelf;
            DKTile *t = weakTile;
            if (!s || !t) return;
            s.longPressMenuTimer = nil;
            if (s.pressedTile != t || s.draggedTile != nil || s.contextMenuOpen) return;
            // Confirm pointer has not moved beyond Dock.app's 5pt Chebyshev drag threshold
            NSPoint cur = NSEvent.mouseLocation;
            if (MAX(fabs(cur.x - downScreen.x), fabs(cur.y - downScreen.y)) > 5.0) return;

            s.longPressMenuOpened = YES;
            s.pressedTile = nil;
            if (s.model.preferences.enablePressScale) {
                [t endPressScaleAtMs:CACurrentMediaTime() * 1000.0];
            }
            NSEvent *ev = s.mouseDownEvent;
            s.mouseDownEvent = nil;
            [s presentContextMenuForTile:t inMiniPlayer:NO atScreenPoint:downScreen localPt:downLocal fallbackEvent:ev];
        }];
    }
}

- (void)clearDragMergeCandidate {
    [self.mergeDwellTimer invalidate];
    self.mergeDwellTimer = nil;
    if (self.mergeTargetTile) {
        self.mergeTargetTile.layer.mergeTargetHighlighted = NO;
        self.mergeTargetTile = nil;
    }
    self.pendingMergeCandidate = nil;
    if (self.tileDragWindow) {
        self.tileDragWindow.alphaValue = 1.0;
    }
}

- (BOOL)isTileHostingExpandedWidgetPill:(nullable DKTile *)tile {
    if (!tile) return NO;
    if ([tile.bundleIdentifier isEqualToString:@"com.apple.MobileSMS"] &&
        self.model.preferences.showMessagesPill && self.messagesPillSpringPos > 0.25) {
        return YES;
    }
    if ([self isCalendarTile:tile] &&
        self.model.preferences.showCalendarWidget &&
        self.model.preferences.calendarDisplayStyle == DKCalendarDisplayStyleInlineDock &&
        self.calendarPillSpringPos > 0.25) {
        return YES;
    }
    if ([self isWeatherTile:tile] &&
        self.model.preferences.showWeatherWidget &&
        self.model.preferences.weatherDisplayStyle == DKWeatherDisplayStyleInlineDock &&
        self.weatherPillSpringPos > 0.25) {
        return YES;
    }
    return NO;
}

- (BOOL)isLocalPointInTrashDropZone:(NSPoint)localPt {
    DKTile *trash = self.model.trashTile;
    if (!trash || CGRectIsEmpty(trash.currentFrame)) return NO;
    NSRect tf = trash.currentFrame;
    DKOrientation orient = self.model.preferences.orientation;
    NSRect floorF = NSIsEmptyRect(self.lastLocalDockBaseFloorRect) ? self.floorView.frame : self.lastLocalDockBaseFloorRect;
    // Generous Fitts's-Law drop zone covering Trash tile + trailing floor end-cap so drops aimed at Trash
    // NEVER slip past Trash into "Pin to Dock" or trigger an App Group merge!
    NSRect zone = NSInsetRect(tf, -10.0, -14.0);
    if (!NSIsEmptyRect(floorF)) {
        if (orient == DKOrientationBottom) {
            CGFloat rightMax = MAX(NSMaxX(zone), NSMaxX(floorF) + 24.0);
            zone.size.width = rightMax - zone.origin.x;
            zone.origin.y = MIN(zone.origin.y, floorF.origin.y - 10.0);
            zone.size.height = MAX(NSMaxY(zone), NSMaxY(floorF) + 20.0) - zone.origin.y;
        } else {
            CGFloat bottomMin = MIN(zone.origin.y, floorF.origin.y - 24.0);
            zone.size.height = NSMaxY(zone) - bottomMin;
            zone.origin.y = bottomMin;
            zone.origin.x = MIN(zone.origin.x, floorF.origin.x - 10.0);
            zone.size.width = MAX(NSMaxX(zone), NSMaxX(floorF) + 20.0) - zone.origin.x;
        }
    }
    return NSPointInRect(localPt, zone);
}

- (void)setTrashDropTargetActive:(BOOL)active isInternalDrag:(BOOL)isInternalDrag commandHeld:(BOOL)commandHeld {
    DKTile *trash = self.model.trashTile;
    if (!trash) return;
    BOOL prevActive = isInternalDrag ? self.internalDragOverTrash : self.externalDragOverTrash;
    if (isInternalDrag) {
        self.internalDragOverTrash = active;
    } else {
        self.externalDragOverTrash = active;
    }
    BOOL anyActive = self.internalDragOverTrash || self.externalDragOverTrash;
    // Exact Dock.app -[DOCKTrashTile dragEnter:] (0x1000713c8): darken Trash icon natively via setSelected:,
    // NEVER paint the blue App Group merge halo on Trash!
    trash.layer.mergeTargetHighlighted = NO;
    [trash.layer setPressedDimmed:anyActive animated:YES];

    if (anyActive) {
        NSScreen *screen = [self targetScreen];
        if (screen && !CGRectIsEmpty(trash.currentFrame)) {
            NSString *tip = nil;
            if (!isInternalDrag && self.trashShowingEject) {
                tip = NSLocalizedString(@"Eject", nil);
            } else if (isInternalDrag && !commandHeld) {
                // Exact Dock.app 0x100032928 ("TrashRemoveFromDock" -> "Remove from Dock")
                tip = NSLocalizedString(@"Remove from Dock", nil);
            } else {
                tip = NSLocalizedString(@"Move to Trash", nil);
            }
            NSRect wf = self.dockWindow.frame;
            NSRect sr = NSOffsetRect(trash.currentFrame, wf.origin.x, wf.origin.y);
            [self.labelWindow showLabel:tip
                         secondaryLabel:nil
                            forTileRect:sr
                            orientation:self.model.preferences.orientation
                                 screen:screen];
        }
    } else if (prevActive) {
        [self.labelWindow hideTooltip];
    }
}

- (nullable DKTile *)mergeCandidateForDraggedTile:(DKTile *)dragged atLocalPoint:(NSPoint)localPt {
    if (!dragged || dragged.kind != DKTileKindApplication ||
        dragged == self.model.finderTile ||
        dragged.kind == DKTileKindTrash || dragged == self.model.trashTile) {
        return nil;
    }
    // Never trigger an App Group merge when the pointer is over Trash!
    if ([self isLocalPointInTrashDropZone:localPt]) {
        return nil;
    }
    // Widget Dock pills (Messages, Calendar, Weather, Mini Player) reorder freely across the Dock
    // and NEVER merge into an App Group!
    if (self.draggingWidgetAttachedTile || [self isTileHostingExpandedWidgetPill:dragged]) {
        return nil;
    }
    for (DKTile *cand in self.model.allTiles) {
        if (cand == dragged || cand == self.model.finderTile ||
            cand.kind == DKTileKindTrash || cand == self.model.trashTile) continue;
        if ([self isTileHostingExpandedWidgetPill:cand]) continue;
        BOOL eligible = (cand.kind == DKTileKindAppGroup) ||
                        (cand.kind == DKTileKindApplication && [self.model tileIsInAppsSection:cand]);
        if (!eligible) continue;
        NSRect frame = cand.currentFrame;
        if (NSIsEmptyRect(frame)) continue;
        // Narrow inner 42% horizontal / 64% vertical center pocket triggers iOS-style folder merge
        // ONLY when the user intentionally slows down over the target, leaving outer 58% + fast
        // cross-Dock glides 100% dedicated to effortless, buttery Dock reordering.
        NSRect centerPocket = NSInsetRect(frame, frame.size.width * 0.29, frame.size.height * 0.18);
        if (NSPointInRect(localPt, centerPocket)) {
            return cand;
        }
    }
    return nil;
}

- (void)showTileDragWindowWithImage:(nullable NSImage *)image iconSize:(CGFloat)iconSize atScreenPoint:(NSPoint)screenPt {
    [self teardownTileDragWindow];
    CGFloat sz = MAX(48.0, MIN(96.0, iconSize));
    const CGFloat badgeBandH = 26.0;
    CGFloat winW = MAX(sz, 132.0);
    CGFloat winH = sz + badgeBandH;
    NSRect frame = NSMakeRect(screenPt.x - winW * 0.5,
                              screenPt.y - badgeBandH - sz * 0.5,
                              winW,
                              winH);
    NSPanel *dw = [[NSPanel alloc] initWithContentRect:frame
                                             styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    dw.opaque = NO;
    dw.backgroundColor = NSColor.clearColor;
    dw.ignoresMouseEvents = YES;
    dw.level = kCGDockWindowLevel + 5;

    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, winW, winH)];
    root.wantsLayer = YES;
    root.layer.masksToBounds = NO;

    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect((winW - sz) * 0.5, badgeBandH, sz, sz)];
    iv.image = image;
    iv.imageScaling = NSImageScaleProportionallyUpOrDown;
    [root addSubview:iv];

    // Quiet macOS-native frosted action pill ("Remove" / "Remove Group" / "Ungroup") shown only when far off Dock
    NSView *badge = [[NSView alloc] initWithFrame:NSMakeRect((winW - 76.0) * 0.5, 2.0, 76.0, 20.0)];
    badge.wantsLayer = YES;
    badge.layer.cornerRadius = 10.0;
    badge.layer.cornerCurve = kCACornerCurveContinuous;
    badge.layer.backgroundColor = [NSColor colorWithSRGBRed:0.10 green:0.11 blue:0.13 alpha:0.84].CGColor;
    badge.layer.borderWidth = 0.5;
    badge.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.20].CGColor;
    badge.alphaValue = 0.0;

    NSTextField *lbl = [NSTextField labelWithString:@""];
    lbl.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
    lbl.textColor = [NSColor colorWithWhite:1.0 alpha:0.96];
    lbl.alignment = NSTextAlignmentCenter;
    lbl.frame = badge.bounds;
    [badge addSubview:lbl];
    [root addSubview:badge];

    dw.contentView = root;
    [dw orderFrontRegardless];
    self.tileDragWindow = dw;
    self.tileDragBadgeView = badge;
    self.tileDragBadgeLabel = lbl;
    self.tileDragIconSize = sz;
}

- (void)moveTileDragWindowToScreenPoint:(NSPoint)screenPt {
    if (!self.tileDragWindow) return;
    const CGFloat badgeBandH = 26.0;
    CGFloat winW = self.tileDragWindow.frame.size.width;
    CGFloat sz = (self.tileDragIconSize > 1.0) ? self.tileDragIconSize : 60.0;
    [self.tileDragWindow setFrameOrigin:NSMakePoint(screenPt.x - winW * 0.5,
                                                    screenPt.y - badgeBandH - sz * 0.5)];
}

- (void)updateTileDragActionBadgeTitle:(nullable NSString *)title {
    NSView *badge = self.tileDragBadgeView;
    NSTextField *lbl = self.tileDragBadgeLabel;
    if (!badge || !lbl || !self.tileDragWindow) return;

    if (title.length == 0) {
        if (badge.alphaValue > 0.01) {
            badge.alphaValue = 0.0;
        }
        return;
    }

    if (![lbl.stringValue isEqualToString:title]) {
        lbl.stringValue = title;
        NSSize tsz = [title sizeWithAttributes:@{ NSFontAttributeName: lbl.font }];
        CGFloat pillW = MIN(self.tileDragWindow.frame.size.width - 4.0, MAX(64.0, ceil(tsz.width) + 18.0));
        CGFloat pillH = 20.0;
        CGFloat winW = self.tileDragWindow.frame.size.width;
        badge.frame = NSMakeRect(round((winW - pillW) * 0.5), 2.0, pillW, pillH);
        lbl.frame = NSMakeRect(0.0, floor((pillH - ceil(tsz.height)) * 0.5) - 0.5, pillW, ceil(tsz.height) + 1.0);
    }
    if (badge.alphaValue < 0.99) {
        badge.alphaValue = 1.0;
    }
}

- (void)updateDraggedTileBadgeAtScreenPoint:(NSPoint)screenPt modifierFlags:(NSEventModifierFlags)mods {
    if (!self.draggedTile || !self.draggedTile.isRemovable || self.draggingWidgetAttachedTile) {
        [self updateTileDragActionBadgeTitle:nil];
        return;
    }
    NSPoint localPt = [self.dockWindow convertPointFromScreen:screenPt];
    if ([self isLocalPointInTrashDropZone:localPt]) {
        BOOL cmdHeld = ((mods & NSEventModifierFlagCommand) != 0);
        BOOL canTrashFile = cmdHeld && self.draggedTile.path.length > 0 &&
            ![DKActions isProtectedTrashURL:[NSURL fileURLWithPath:self.draggedTile.path]];
        [self updateTileDragActionBadgeTitle:canTrashFile
            ? NSLocalizedString(@"Move to Trash", nil)
            : NSLocalizedString(@"Remove", nil)];
        return;
    }
    DKFloatRect ff = self.lastLayout.floorFrame;
    NSRect floorRect = NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
    NSRect keepZone = NSInsetRect(floorRect, -110.0, -110.0);
    if (NSPointInRect(screenPt, keepZone)) {
        [self updateTileDragActionBadgeTitle:nil];
        return;
    }
    if (self.draggedTile.kind == DKTileKindAppGroup) {
        BOOL optHeld = ((mods & NSEventModifierFlagOption) != 0);
        [self updateTileDragActionBadgeTitle:optHeld
            ? NSLocalizedString(@"Ungroup", nil)
            : NSLocalizedString(@"Remove Group", nil)];
    } else {
        [self updateTileDragActionBadgeTitle:NSLocalizedString(@"Remove", nil)];
    }
}

- (void)teardownTileDragWindow {
    if (self.dragFlagsMonitor) {
        [NSEvent removeMonitor:self.dragFlagsMonitor];
        self.dragFlagsMonitor = nil;
    }
    if (self.tileDragWindow) {
        [self.tileDragWindow orderOut:nil];
        self.tileDragWindow = nil;
    }
    self.tileDragBadgeView = nil;
    self.tileDragBadgeLabel = nil;
    self.tileDragIconSize = 0.0;
}

- (BOOL)beginDragOutOfAppRecord:(DKTileRecord *)record
                  fromGroupTile:(DKTile *)sourceGroup
                        atIndex:(NSUInteger)index
                  atScreenPoint:(NSPoint)startScreenPt {
    if (!record || !sourceGroup || sourceGroup.kind != DKTileKindAppGroup) return NO;
    if (index >= sourceGroup.groupItems.count) return NO;

    [self.appGroupController dismissAnimated:YES];
    self.appGroupOpenFreeze = NO;
    [self.labelWindow hideTooltip];

    NSImage *ic = nil;
    if ([record.bundleIdentifier isEqualToString:@"com.apple.iCal"]) {
        ic = [DKTrashMonitor calendarIconForDate:NSDate.date size:128.0];
    } else if (record.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:record.path]) {
        ic = [NSWorkspace.sharedWorkspace iconForFile:record.path];
    } else if (record.bundleIdentifier.length > 0) {
        NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:record.bundleIdentifier];
        if (u) ic = [NSWorkspace.sharedWorkspace iconForFile:u.path];
    }
    if (!ic) ic = [NSImage imageNamed:NSImageNameApplicationIcon];

    CGFloat iconSz = MAX(52.0, MIN(84.0, (CGFloat)self.model.preferences.tileSize));
    [self showTileDragWindowWithImage:ic iconSize:iconSz atScreenPoint:startScreenPt];

    __block DKTile *targetGroupTile = nil;
    __block NSUInteger plannedGapIdx = NSNotFound;
    __block BOOL inDockZone = NO;
    __block BOOL overTrash = NO;
    __block BOOL farOffDock = NO;
    __block BOOL cancelled = NO;
    NSPoint curPt = startScreenPt;

    void (^updateAtPoint)(NSPoint) = ^(NSPoint sp) {
        [self moveTileDragWindowToScreenPoint:sp];
        DKFloatRect ff = self.lastLayout.floorFrame;
        NSRect floorRect = NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
        NSRect dockZone = NSInsetRect(floorRect, -64.0, -64.0);
        NSRect keepZone = NSInsetRect(floorRect, -110.0, -110.0);
        NSPoint localPt = [self.dockWindow convertPointFromScreen:sp];

        if ([self isLocalPointInTrashDropZone:localPt]) {
            inDockZone = NO;
            overTrash = YES;
            farOffDock = NO;
            targetGroupTile = nil;
            plannedGapIdx = NSNotFound;
            [self setExternalDragHighlightTileInternal:nil];
            [self setExternalDragGapOpen:NO atIndex:0];
            BOOL cmdHeld = ((NSEvent.modifierFlags & NSEventModifierFlagCommand) != 0);
            BOOL canTrash = cmdHeld && record.path.length > 0 &&
                ![DKActions isProtectedTrashURL:[NSURL fileURLWithPath:record.path]];
            [self setTrashDropTargetActive:YES isInternalDrag:YES commandHeld:canTrash];
            [self updateTileDragActionBadgeTitle:canTrash
                ? NSLocalizedString(@"Move to Trash", nil)
                : NSLocalizedString(@"Remove", nil)];
        } else if (NSPointInRect(sp, dockZone)) {
            if (overTrash) {
                overTrash = NO;
                [self setTrashDropTargetActive:NO isInternalDrag:YES commandHeld:NO];
            }
            inDockZone = YES;
            farOffDock = NO;
            [self updateTileDragActionBadgeTitle:nil];

            // Allow dropping directly into a different App Group tile on the Dock (NEVER Trash!)
            DKTile *groupHit = nil;
            for (DKTile *cand in self.model.allTiles) {
                if (cand.kind != DKTileKindAppGroup || cand == sourceGroup) continue;
                NSRect pocket = NSInsetRect(cand.currentFrame, cand.currentFrame.size.width * 0.20, cand.currentFrame.size.height * 0.14);
                if (NSPointInRect(localPt, pocket)) {
                    groupHit = cand;
                    break;
                }
            }
            if (groupHit) {
                targetGroupTile = groupHit;
                plannedGapIdx = NSNotFound;
                [self setExternalDragGapOpen:NO atIndex:0];
                [self setExternalDragHighlightTileInternal:groupHit];
            } else {
                targetGroupTile = nil;
                [self setExternalDragHighlightTileInternal:nil];
                plannedGapIdx = [self externalPinIndexForLocalPoint:localPt inAppsSection:YES];
                [self setExternalDragGapOpen:YES atIndex:plannedGapIdx];
            }
        } else {
            if (overTrash) {
                overTrash = NO;
                [self setTrashDropTargetActive:NO isInternalDrag:YES commandHeld:NO];
            }
            inDockZone = NO;
            targetGroupTile = nil;
            plannedGapIdx = NSNotFound;
            [self setExternalDragHighlightTileInternal:nil];
            [self setExternalDragGapOpen:NO atIndex:0];
            farOffDock = !NSPointInRect(sp, keepZone);
            [self updateTileDragActionBadgeTitle:farOffDock ? NSLocalizedString(@"Remove", nil) : nil];
        }
        [self renderFrameAtMs:CACurrentMediaTime() * 1000.0];
    };

    updateAtPoint(curPt);

    NSEventMask trackMask = NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp | NSEventMaskFlagsChanged | NSEventMaskKeyDown;
    BOOL tracking = YES;
    while (tracking) {
        NSEvent *ev = [NSApp nextEventMatchingMask:trackMask
                                         untilDate:[NSDate dateWithTimeIntervalSinceNow:1.0 / 60.0]
                                            inMode:NSEventTrackingRunLoopMode
                                           dequeue:YES];
        curPt = NSEvent.mouseLocation;
        if (!ev) {
            if (!CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)) {
                tracking = NO;
            } else {
                updateAtPoint(curPt);
            }
            continue;
        }
        if (ev.type == NSEventTypeKeyDown) {
            if (ev.keyCode == 53) { // Escape cancels cleanly
                cancelled = YES;
                tracking = NO;
            }
        } else if (ev.type == NSEventTypeLeftMouseUp) {
            updateAtPoint(curPt);
            tracking = NO;
        } else {
            updateAtPoint(curPt);
        }
    }

    [self setTrashDropTargetActive:NO isInternalDrag:YES commandHeld:NO];
    [self clearExternalDragVisualState];
    [self teardownTileDragWindow];

    if (!cancelled) {
        if (overTrash) {
            BOOL cmdHeld = ((NSEvent.modifierFlags & NSEventModifierFlagCommand) != 0);
            if ([self.model removeAppAtIndex:index fromGroupTile:sourceGroup pinBackToDock:NO]) {
                if (sourceGroup.groupItems.count == 0) {
                    [self.model removeTile:sourceGroup];
                }
                if (cmdHeld && record.path.length > 0 && self.model.trashTile) {
                    NSURL *u = [NSURL fileURLWithPath:record.path];
                    if (![DKActions isProtectedTrashURL:u]) {
                        [self.actions handleFileDrop:@[u] ontoTile:self.model.trashTile confirmTrash:NO];
                    }
                } else {
                    DKShowPoofAtScreenPoint(curPt);
                }
            }
        } else if (targetGroupTile && targetGroupTile != sourceGroup) {
            [self.model moveAppAtIndex:index fromGroupTile:sourceGroup toGroupTile:targetGroupTile];
        } else if (inDockZone && plannedGapIdx != NSNotFound) {
            [self.model moveAppAtIndex:index fromGroupTile:sourceGroup toDockOverallIndex:plannedGapIdx];
        } else if (farOffDock) {
            if ([self.model removeAppAtIndex:index fromGroupTile:sourceGroup pinBackToDock:NO]) {
                if (sourceGroup.groupItems.count == 0) {
                    [self.model removeTile:sourceGroup];
                }
                DKShowPoofAtScreenPoint(curPt);
            }
        }
    }

    [self relayoutImmediate];
    [self reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
    return YES;
}

- (void)beginDraggingTile:(DKTile *)tile atScreenPoint:(NSPoint)screenPt {
    self.draggedTile = tile;
    self.lastDragScreenPt = screenPt;
    self.lastDragTimestampSec = CACurrentMediaTime();
    self.smoothedDragSpeed = 0.0;
    if ([self isTileHostingExpandedWidgetPill:tile]) {
        self.draggingWidgetAttachedTile = YES;
    }
    [self stopFishing];
    [self clearDragMergeCandidate];
    [self.labelWindow hideTooltip];
    [self.stackController dismiss];
    [self.appGroupController dismiss];
    [self.calendarPeekController dismissAnimated:NO];
    [self.weatherPeekController dismissAnimated:NO];

    CGFloat sz = MAX(48.0, MIN(96.0, tile.currentFrame.size.width));
    NSImage *dragImg = (tile.kind == DKTileKindAppGroup)
        ? [DKTile renderAppGroupIconForItems:tile.groupItems darkAppearance:[self isDarkAppearance]]
        : tile.icon;
    [self showTileDragWindowWithImage:dragImg iconSize:sz atScreenPoint:screenPt];

    __weak typeof(self) weakSelf = self;
    self.dragFlagsMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^NSEvent * _Nullable(NSEvent *ev) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s && s.draggedTile) {
            [s updateDraggedTileBadgeAtScreenPoint:NSEvent.mouseLocation modifierFlags:ev.modifierFlags];
        }
        return ev;
    }];
}

+ (NSUInteger)steadyDragReorderTargetIndexForCurrentIndex:(NSUInteger)curIdx
                                           pointerPrimary:(CGFloat)pointerPrimary
                                              slotCenters:(const CGFloat *)centers
                                                    count:(NSUInteger)count
                                                 minIndex:(NSUInteger)minIdx
                                                 maxIndex:(NSUInteger)maxIdx
                                               hysteresis:(CGFloat)hysteresis
                                        primaryIncreasing:(BOOL)primaryIncreasing {
    if (count == 0 || curIdx >= count || minIdx > maxIdx || maxIdx >= count) return curIdx;
    CGFloat curCenter = centers[curIdx];
    NSUInteger target = curIdx;
    if (primaryIncreasing) {
        if (pointerPrimary > curCenter) {
            for (NSUInteger j = curIdx + 1; j <= maxIdx; ++j) {
                if (centers[j] < -1e8) continue;
                if (pointerPrimary > centers[j] + hysteresis) {
                    target = j;
                } else {
                    break;
                }
            }
        } else if (pointerPrimary < curCenter) {
            for (NSInteger j = (NSInteger)curIdx - 1; j >= (NSInteger)minIdx; --j) {
                if (centers[j] < -1e8) continue;
                if (pointerPrimary < centers[j] - hysteresis) {
                    target = (NSUInteger)j;
                } else {
                    break;
                }
            }
        }
    } else {
        // Vertical Dock (top-to-bottom: higher AppKit Y = lower index) or RTL horizontal
        if (pointerPrimary < curCenter) {
            for (NSUInteger j = curIdx + 1; j <= maxIdx; ++j) {
                if (centers[j] < -1e8) continue;
                if (pointerPrimary < centers[j] - hysteresis) {
                    target = j;
                } else {
                    break;
                }
            }
        } else if (pointerPrimary > curCenter) {
            for (NSInteger j = (NSInteger)curIdx - 1; j >= (NSInteger)minIdx; --j) {
                if (centers[j] < -1e8) continue;
                if (pointerPrimary > centers[j] + hysteresis) {
                    target = (NSUInteger)j;
                } else {
                    break;
                }
            }
        }
    }
    return target;
}

#pragma mark - Draggable Widget Dock Pills (Mini Player, Weather, Calendar, Messages)

- (NSString *)prefKeyForWidgetPill:(DKDraggedWidgetPill)pill {
    switch (pill) {
        case DKDraggedWidgetPillMiniPlayer: return @"miniplayer";
        case DKDraggedWidgetPillWeather:    return @"weather";
        case DKDraggedWidgetPillCalendar:   return @"calendar";
        case DKDraggedWidgetPillMessages:   return @"messages";
        default: return @"";
    }
}

- (DKDraggedWidgetPill)expandedWidgetPillForTile:(nullable DKTile *)tile {
    if (!tile) return DKDraggedWidgetPillNone;
    if ([tile.bundleIdentifier isEqualToString:@"com.apple.MobileSMS"] &&
        self.model.preferences.showMessagesPill && self.messagesPillSpringPos > 0.25) {
        return DKDraggedWidgetPillMessages;
    }
    if ([self isCalendarTile:tile] &&
        self.model.preferences.showCalendarWidget &&
        self.model.preferences.calendarDisplayStyle == DKCalendarDisplayStyleInlineDock &&
        self.calendarPillSpringPos > 0.25) {
        return DKDraggedWidgetPillCalendar;
    }
    if ([self isWeatherTile:tile] &&
        self.model.preferences.showWeatherWidget &&
        self.model.preferences.weatherDisplayStyle == DKWeatherDisplayStyleInlineDock &&
        self.weatherPillSpringPos > 0.25) {
        return DKDraggedWidgetPillWeather;
    }
    return DKDraggedWidgetPillNone;
}

- (void)promoteAndBeginDraggingWidgetPill:(DKDraggedWidgetPill)pill atScreenPoint:(NSPoint)screenPt {
    if (pill == DKDraggedWidgetPillNone) return;
    DKPreferences *prefs = self.model.preferences;
    NSArray<DKTile *> *tiles = self.model.allTiles;

    // Seed standalone dock index directly from the attached tile's exact current slot (0.0px jump!)
    // so Messages, Calendar, and Weather can glide freely across the entire Dock (including past separators!).
    if (pill == DKDraggedWidgetPillMessages && prefs.messagesPillDockIndex < 0) {
        NSUInteger idx = [tiles indexOfObjectPassingTest:^BOOL(DKTile *t, NSUInteger i, BOOL *stop) {
            (void)i;
            if ([t.bundleIdentifier isEqualToString:@"com.apple.MobileSMS"]) { *stop = YES; return YES; }
            return NO;
        }];
        if (idx != NSNotFound) {
            prefs.messagesPillDockIndex = (NSInteger)MAX((NSUInteger)1, idx);
        }
    } else if (pill == DKDraggedWidgetPillCalendar && prefs.calendarPillDockIndex < 0) {
        NSUInteger idx = [tiles indexOfObjectPassingTest:^BOOL(DKTile *t, NSUInteger i, BOOL *stop) {
            (void)i;
            if ([self isCalendarTile:t]) { *stop = YES; return YES; }
            return NO;
        }];
        if (idx != NSNotFound) {
            prefs.calendarPillDockIndex = (NSInteger)MAX((NSUInteger)1, idx);
        }
    } else if (pill == DKDraggedWidgetPillWeather && prefs.weatherPillDockIndex < 0) {
        NSUInteger idx = [tiles indexOfObjectPassingTest:^BOOL(DKTile *t, NSUInteger i, BOOL *stop) {
            (void)i;
            if ([self isWeatherTile:t]) { *stop = YES; return YES; }
            return NO;
        }];
        if (idx != NSNotFound) {
            prefs.weatherPillDockIndex = (NSInteger)MAX((NSUInteger)1, idx);
        }
    }

    if (self.pressedTile) {
        [self.pressedTile.layer setPressedDimmed:NO animated:NO];
        if (self.pressedTile.identifier) self.iconGlassViews[self.pressedTile.identifier].appIconPressed = NO;
        self.pressedTile = nil;
    }
    [self stopFishing];
    // Relayout once before snapshotting so standaloneMode renders the integrated app icon cleanly inside the drag preview!
    [self relayoutImmediate];
    [self beginDraggingWidgetPill:pill atScreenPoint:screenPt];
}

- (BOOL)moveWidgetPillWithKey:(NSString *)pillKey toDockIndex:(NSInteger)dockIndex {
    DKPreferences *p = self.model.preferences;
    NSUInteger count = self.model.allTiles.count;
    NSInteger clamped = dockIndex;
    if (clamped >= 0) {
        NSInteger maxIdx = (NSInteger)count;
        if (clamped < 1 && count > 1) clamped = 1;
        if (clamped > maxIdx) clamped = maxIdx;
    }
    if ([pillKey isEqualToString:@"miniplayer"]) {
        p.miniPlayerDockIndex = clamped;
    } else if ([pillKey isEqualToString:@"weather"]) {
        p.weatherPillDockIndex = clamped;
    } else if ([pillKey isEqualToString:@"calendar"]) {
        p.calendarPillDockIndex = clamped;
    } else if ([pillKey isEqualToString:@"messages"]) {
        p.messagesPillDockIndex = clamped;
    } else {
        return NO;
    }
    [p save];
    [self relayoutImmediate];
    return YES;
}

- (void)showWidgetPillDragWindowForPill:(DKDraggedWidgetPill)pill atScreenPoint:(NSPoint)screenPt {
    [self teardownTileDragWindow];
    CALayer *srcLayer = nil;
    CGFloat radius = 16.0;
    if (pill == DKDraggedWidgetPillMiniPlayer) {
        srcLayer = self.miniPlayerLayer;
        radius = MAX(12.0, self.miniPlayerLayer.cardCornerRadius);
    } else if (pill == DKDraggedWidgetPillWeather) {
        srcLayer = self.weatherPillLayer;
        radius = MAX(12.0, self.weatherPillLayer.capsuleCornerRadius);
    } else if (pill == DKDraggedWidgetPillCalendar) {
        srcLayer = self.calendarPillLayer;
        radius = MAX(12.0, self.calendarPillLayer.capsuleCornerRadius);
    } else if (pill == DKDraggedWidgetPillMessages) {
        srcLayer = self.messagesPillLayer;
        radius = MAX(12.0, self.messagesPillLayer.capsuleCornerRadius);
    }
    if (!srcLayer || srcLayer.bounds.size.width < 12.0 || srcLayer.bounds.size.height < 12.0) return;

    CGSize sz = srcLayer.bounds.size;
    CGFloat scale = self.dockWindow.backingScaleFactor;
    if (scale <= 0.0) scale = NSScreen.mainScreen.backingScaleFactor;
    if (scale <= 0.0) scale = 2.0;
    size_t pw = (size_t)ceil(sz.width * scale);
    size_t ph = (size_t)ceil(sz.height * scale);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, pw, ph, 8, pw * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    NSImage *snapImg = nil;
    if (ctx) {
        CGContextScaleCTM(ctx, scale, scale);
        float prevOp = srcLayer.opacity;
        srcLayer.opacity = 1.0f;
        [srcLayer renderInContext:ctx];
        srcLayer.opacity = prevOp;
        CGImageRef cg = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        if (cg) {
            snapImg = [[NSImage alloc] initWithCGImage:cg size:sz];
            CGImageRelease(cg);
        }
    }

    CGFloat pad = 10.0;
    CGFloat winW = sz.width + pad * 2.0;
    CGFloat winH = sz.height + pad * 2.0;
    NSRect frame = NSMakeRect(screenPt.x - winW * 0.5, screenPt.y - winH * 0.5, winW, winH);
    NSPanel *dw = [[NSPanel alloc] initWithContentRect:frame
                                             styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    dw.opaque = NO;
    dw.backgroundColor = NSColor.clearColor;
    dw.ignoresMouseEvents = YES;
    dw.hasShadow = YES;
    dw.level = kCGDockWindowLevel + 5;

    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, winW, winH)];
    root.wantsLayer = YES;
    root.layer.masksToBounds = NO;

    DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:NSMakeRect(pad, pad, sz.width, sz.height)];
    glass.glassStyle = DKGlassStyleLiquidSquircle;
    glass.darkAppearance = [self isDarkAppearance];
    glass.cornerRadius = radius;
    [root addSubview:glass];

    if (snapImg) {
        NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(pad, pad, sz.width, sz.height)];
        iv.image = snapImg;
        iv.imageScaling = NSImageScaleAxesIndependently;
        [root addSubview:iv positioned:NSWindowAbove relativeTo:glass];
    }

    dw.contentView = root;
    [dw orderFrontRegardless];
    self.tileDragWindow = dw;
    self.tileDragIconSize = sz.height;
}

- (void)beginDraggingWidgetPill:(DKDraggedWidgetPill)pill atScreenPoint:(NSPoint)screenPt {
    if (pill == DKDraggedWidgetPillNone) return;
    self.draggedWidgetPill = pill;
    [self stopFishing];
    [self cancelHoverOverlayTimers];
    [self.labelWindow hideTooltip];
    [self.stackController dismiss];
    [self.appGroupController dismiss];
    [self.windowPreviewController dismissAnimated:NO];
    [self.calendarPeekController dismissAnimated:NO];
    [self.weatherPeekController dismissAnimated:NO];
    [self showWidgetPillDragWindowForPill:pill atScreenPoint:screenPt];
    [NSCursor.closedHandCursor set];
    [self relayoutImmediate];
}

- (void)updateDraggedWidgetPillAtScreenPoint:(NSPoint)screenPt {
    if (self.draggedWidgetPill == DKDraggedWidgetPillNone) return;
    if (self.tileDragWindow) {
        NSSize ws = self.tileDragWindow.frame.size;
        [self.tileDragWindow setFrameOrigin:NSMakePoint(screenPt.x - ws.width * 0.5,
                                                        screenPt.y - ws.height * 0.5)];
    }

    DKPreferences *prefs = self.model.preferences;
    NSArray<DKTile *> *tiles = self.model.allTiles;
    NSUInteger count = tiles.count;
    if (count < 2) return;

    NSPoint localPt = [self.dockWindow convertPointFromScreen:screenPt];
    BOOL isHoriz = (prefs.orientation == DKOrientationBottom);
    CGFloat pointerPrimary = isHoriz ? localPt.x : localPt.y;
    BOOL primaryInc = (self.lastSteadyTileCenters.length == count * sizeof(CGFloat)) ? self.lastSteadyPrimaryIncreasing : isHoriz;
    CGFloat effTile = MAX(24.0, (CGFloat)self.lastLayout.tileSize);
    CGFloat hyst = MAX(5.0, effTile * 0.14);

    NSUInteger curIdx = count;
    float pillUnits = 2.0f;
    if (self.draggedWidgetPill == DKDraggedWidgetPillMiniPlayer) {
        curIdx = (self.lastMPInsertIdx != NSNotFound) ? self.lastMPInsertIdx : count;
        pillUnits = self.lastMPUnits;
    } else if (self.draggedWidgetPill == DKDraggedWidgetPillWeather) {
        curIdx = (self.lastWeatherStandaloneInsertIdx != NSNotFound) ? self.lastWeatherStandaloneInsertIdx : count;
        pillUnits = self.lastWeatherUnits;
    } else if (self.draggedWidgetPill == DKDraggedWidgetPillCalendar) {
        curIdx = (self.lastCalStandaloneInsertIdx != NSNotFound) ? self.lastCalStandaloneInsertIdx : count;
        pillUnits = self.lastCalUnits;
    } else if (self.draggedWidgetPill == DKDraggedWidgetPillMessages) {
        curIdx = (self.lastMsgStandaloneInsertIdx != NSNotFound) ? self.lastMsgStandaloneInsertIdx : count;
        pillUnits = self.lastMsgUnits;
    }
    if (curIdx < 1) curIdx = 1;
    if (curIdx > count) curIdx = count;

    // Directional steady-state crossing with hysteresis (zero ping-pong even for 3-4 unit wide pills!)
    const CGFloat *steady = (self.lastSteadyTileCenters.length == count * sizeof(CGFloat)) ? self.lastSteadyTileCenters.bytes : NULL;
    NSUInteger targetIdx = curIdx;
    // Advance forward past tiles at index >= curIdx
    for (NSUInteger j = curIdx; j < count; ++j) {
        CGFloat mid = steady ? steady[j] : (isHoriz ? CGRectGetMidX(tiles[j].currentFrame) : CGRectGetMidY(tiles[j].currentFrame));
        if (mid < -1e8) {
            continue; // skip suppressed tile slot
        }
        BOOL crossed = primaryInc ? (pointerPrimary > mid + hyst) : (pointerPrimary < mid - hyst);
        if (crossed) {
            targetIdx = j + 1;
        } else {
            break;
        }
    }
    // Retreat backward past tiles at index < curIdx (only if we didn't advance forward)
    if (targetIdx == curIdx && curIdx > 1) {
        for (NSInteger j = (NSInteger)curIdx - 1; j >= 1; --j) {
            CGFloat mid = steady ? steady[j] : (isHoriz ? CGRectGetMidX(tiles[(NSUInteger)j].currentFrame) : CGRectGetMidY(tiles[(NSUInteger)j].currentFrame));
            if (mid < -1e8) {
                continue;
            }
            BOOL crossed = primaryInc ? (pointerPrimary < mid - hyst) : (pointerPrimary > mid + hyst);
            if (crossed) {
                targetIdx = (NSUInteger)j;
            } else {
                break;
            }
        }
    }
    if (targetIdx < 1) targetIdx = 1;
    if (targetIdx > count) targetIdx = count;

    // Smooth 0.0px-jump slide animation for every tile crossed by the moving widget pill
    BOOL changed = (targetIdx != curIdx);
    if (changed && pillUnits > 0.05f && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        double nowMs = CACurrentMediaTime() * 1000.0;
        NSUInteger lo = MIN(curIdx, targetIdx);
        NSUInteger hi = MAX(curIdx, targetIdx);
        float shiftDir = (targetIdx > curIdx) ? 1.0f : -1.0f;
        for (NSUInteger i = lo; i < hi && i < count; ++i) {
            DKTile *crossedTile = tiles[i];
            if (crossedTile.layer.hidden) continue;
            float steadyTarget = crossedTile.positionUnitAnim.to;
            [crossedTile setPositionUnitImmediate:(crossedTile.positionUnitAnim.now + shiftDir * pillUnits)];
            [crossedTile animatePositionUnitTo:steadyTarget atMs:nowMs durationMs:DK_MOVE_SPEED_MS];
        }
        [self wakeupAnimationLoop];
    }

    // Smoothly swap relative order with any co-located standalone pill at targetIdx (with hysteresis!)
    NSString *dragKey = [self prefKeyForWidgetPill:self.draggedWidgetPill];
    NSMutableArray<NSString *> *order = [prefs.widgetPillOrder mutableCopy]
        ?: [NSMutableArray arrayWithArray:@[@"messages", @"calendar", @"weather", @"miniplayer"]];
    for (NSString *req in @[@"messages", @"calendar", @"weather", @"miniplayer"]) {
        if (![order containsObject:req]) [order addObject:req];
    }
    for (NSString *otherKey in @[@"messages", @"calendar", @"weather", @"miniplayer"]) {
        if ([otherKey isEqualToString:dragKey]) continue;
        NSUInteger otherIdx = NSNotFound;
        CGRect otherFrame = CGRectZero;
        if ([otherKey isEqualToString:@"messages"] && self.lastMsgStandaloneInsertIdx != NSNotFound) {
            otherIdx = self.lastMsgStandaloneInsertIdx;
            otherFrame = self.messagesPillCurrentFrame;
        } else if ([otherKey isEqualToString:@"calendar"] && self.lastCalStandaloneInsertIdx != NSNotFound) {
            otherIdx = self.lastCalStandaloneInsertIdx;
            otherFrame = self.calendarPillCurrentFrame;
        } else if ([otherKey isEqualToString:@"weather"] && self.lastWeatherStandaloneInsertIdx != NSNotFound) {
            otherIdx = self.lastWeatherStandaloneInsertIdx;
            otherFrame = self.weatherPillCurrentFrame;
        } else if ([otherKey isEqualToString:@"miniplayer"] && self.lastMPInsertIdx != NSNotFound) {
            otherIdx = self.lastMPInsertIdx;
            otherFrame = self.miniPlayerCurrentFrame;
        }
        if (otherIdx == targetIdx && !CGRectIsEmpty(otherFrame)) {
            CGFloat otherMid = isHoriz ? CGRectGetMidX(otherFrame) : CGRectGetMidY(otherFrame);
            NSUInteger dragPos = [order indexOfObject:dragKey];
            NSUInteger otherPos = [order indexOfObject:otherKey];
            if (dragPos != NSNotFound && otherPos != NSNotFound) {
                BOOL wantBefore = primaryInc ? (pointerPrimary < otherMid - hyst) : (pointerPrimary > otherMid + hyst);
                BOOL wantAfter = primaryInc ? (pointerPrimary > otherMid + hyst) : (pointerPrimary < otherMid - hyst);
                if (wantBefore && dragPos > otherPos) {
                    [order removeObjectAtIndex:dragPos];
                    [order insertObject:dragKey atIndex:otherPos];
                    prefs.widgetPillOrder = order;
                    changed = YES;
                } else if (wantAfter && dragPos < otherPos) {
                    [order removeObjectAtIndex:dragPos];
                    [order insertObject:dragKey atIndex:otherPos];
                    prefs.widgetPillOrder = order;
                    changed = YES;
                }
            }
        }
    }

    if (self.draggedWidgetPill == DKDraggedWidgetPillMiniPlayer) {
        prefs.miniPlayerDockIndex = (NSInteger)targetIdx;
    } else if (self.draggedWidgetPill == DKDraggedWidgetPillWeather) {
        prefs.weatherPillDockIndex = (NSInteger)targetIdx;
    } else if (self.draggedWidgetPill == DKDraggedWidgetPillCalendar) {
        prefs.calendarPillDockIndex = (NSInteger)targetIdx;
    } else if (self.draggedWidgetPill == DKDraggedWidgetPillMessages) {
        prefs.messagesPillDockIndex = (NSInteger)targetIdx;
    }
    if (changed) {
        [self relayoutImmediate];
    }
}

- (void)dockViewMouseDragged:(NSEvent *)event {
    NSPoint screenPt = [self.dockWindow convertPointToScreen:event.locationInWindow];
    self.lastScreenMouse = screenPt;

    if (self.scrubbingBezelHUD) {
        NSPoint localPt = event.locationInWindow;
        CGPoint hudLocal = CGPointMake(localPt.x - self.bezelHUDCurrentFrame.origin.x,
                                       localPt.y - self.bezelHUDCurrentFrame.origin.y);
        [self applyBezelHUDScrubDragAtLocalPoint:hudLocal inLayer:self.bezelHUDLayer];
        return;
    }

    if (self.draggedWidgetPill != DKDraggedWidgetPillNone) {
        [self updateDraggedWidgetPillAtScreenPoint:screenPt];
        return;
    }

    CGFloat dragDistFromDown = hypot(screenPt.x - self.mouseDownScreenPt.x, screenPt.y - self.mouseDownScreenPt.y);

    if (self.miniPlayerPressedRegion != DKMiniPlayerHitNone) {
        NSPoint localPt = event.locationInWindow;
        CGPoint mpLocal = CGPointMake(localPt.x - self.miniPlayerCurrentFrame.origin.x,
                                      localPt.y - self.miniPlayerCurrentFrame.origin.y);
        if (self.miniPlayerPressedRegion == DKMiniPlayerHitProgressBar) {
            DKNowPlayingSnapshot *snap = self.nowPlayingMonitor.currentSnapshot;
            if (snap && snap.duration > 0.5) {
                double frac = [self.miniPlayerLayer progressFractionAtLocalPoint:mpLocal];
                [self.nowPlayingMonitor seekToSeconds:frac * snap.duration];
            }
            return;
        }
        // Dragging >= 6pt anywhere on Mini Player (outside scrub bar) smoothly reorders it along the Dock
        if (dragDistFromDown >= 6.0) {
            self.miniPlayerPressedRegion = DKMiniPlayerHitNone;
            self.miniPlayerLayer.pressedRegion = DKMiniPlayerHitNone;
            [self beginDraggingWidgetPill:DKDraggedWidgetPillMiniPlayer atScreenPoint:screenPt];
            [self updateDraggedWidgetPillAtScreenPoint:screenPt];
            return;
        }
        if (NSPointInRect(localPt, self.miniPlayerCurrentFrame)) {
            DKMiniPlayerHitRegion cur = [self.miniPlayerLayer hitRegionAtLocalPoint:mpLocal];
            self.miniPlayerLayer.pressedRegion = (cur == self.miniPlayerPressedRegion) ? cur : DKMiniPlayerHitNone;
        } else {
            self.miniPlayerLayer.pressedRegion = DKMiniPlayerHitNone;
        }
        return;
    }

    // Dragging >= 6pt on Weather Pill reorders it freely across the entire Dock (including past separators!)
    if (self.weatherPillPressed) {
        if (dragDistFromDown >= 6.0) {
            self.weatherPillPressed = NO;
            self.weatherPillLayer.pressed = NO;
            [self promoteAndBeginDraggingWidgetPill:DKDraggedWidgetPillWeather atScreenPoint:screenPt];
            [self updateDraggedWidgetPillAtScreenPoint:screenPt];
            return;
        } else {
            return;
        }
    }

    // Dragging >= 6pt on Calendar Pill reorders it freely across the entire Dock (including past separators!)
    if (self.calendarPillPressed) {
        if (dragDistFromDown >= 6.0) {
            self.calendarPillPressed = NO;
            self.calendarPillLayer.pressed = NO;
            [self promoteAndBeginDraggingWidgetPill:DKDraggedWidgetPillCalendar atScreenPoint:screenPt];
            [self updateDraggedWidgetPillAtScreenPoint:screenPt];
            return;
        } else {
            return;
        }
    }

    // Dragging >= 6pt anywhere on Messages Pill reorders Messages + unread avatars freely across the entire Dock!
    if (self.pressedMessagesAvatarIndex >= 0 || self.messagesPillBodyPressed) {
        if (dragDistFromDown >= 6.0) {
            self.pressedMessagesAvatarIndex = -1;
            self.messagesPillLayer.pressedAvatarIndex = -1;
            self.messagesPillBodyPressed = NO;
            [self promoteAndBeginDraggingWidgetPill:DKDraggedWidgetPillMessages atScreenPoint:screenPt];
            [self updateDraggedWidgetPillAtScreenPoint:screenPt];
            return;
        } else {
            return;
        }
    }

    // 1. Live separator drag-to-resize (exact Dock 15/26/27 _handleResizeDockEvent:type: + safe inline pill bounds)
    if (self.draggingSeparatorResize) {
        DKOrientation o = self.model.preferences.orientation;
        CGFloat delta = 0.0;
        if (o == DKOrientationBottom) delta = screenPt.y - self.mouseDownScreenPt.y;
        else if (o == DKOrientationLeft) delta = screenPt.x - self.mouseDownScreenPt.x;
        else delta = self.mouseDownScreenPt.x - screenPt.x;

        BOOL hasInlinePills = (self.miniPlayerSpringPos > 0.1 ||
                               self.messagesPillSpringPos > 0.1 ||
                               self.calendarPillSpringPos > 0.1 ||
                               self.weatherPillSpringPos > 0.1);
        NSScreen *screen = [self targetScreen];
        CGFloat screenPrimary = screen
            ? ((o == DKOrientationBottom) ? screen.frame.size.width : screen.frame.size.height)
            : 0.0;
        float totalUnits = (self.lastLayout.tileSize > 1.0f && self.lastLayout.barWidth > 1.0f)
            ? (self.lastLayout.barWidth / self.lastLayout.tileSize)
            : (float)self.model.allTiles.count;
        BOOL optionHeld = ((event.modifierFlags & NSEventModifierFlagOption) != 0);
        float nextSize = [DKDockBarController clampedInteractiveResizeTileSizeForRawSize:(self.resizeStartTileSize + (float)delta)
                                                                          hasInlinePills:hasInlinePills
                                                                           screenPrimary:screenPrimary
                                                                              totalUnits:totalUnits
                                                                             modernGlass:self.floorView.usesNativeGlassEffectView
                                                                              optionHeld:optionHeld];
        if (o == DKOrientationBottom) {
            [NSCursor.resizeUpDownCursor set];
        } else {
            [NSCursor.resizeLeftRightCursor set];
        }
        if (fabsf(nextSize - self.model.preferences.tileSize) >= 0.5f) {
            self.model.preferences.tileSize = nextSize;
            [self relayoutImmediate];
        }
        return;
    }

    // 2. Tile drag-reorder / drag-out-to-remove (matches Dock.app 0x100083a80 5pt Chebyshev threshold)
    if (!self.pressedTile) return;
    CGFloat chebDist = MAX(fabs(screenPt.x - self.mouseDownScreenPt.x), fabs(screenPt.y - self.mouseDownScreenPt.y));
    if (chebDist > 5.0) {
        [self cancelLongPressMenuTimer];
    }
    if (!self.pressedTile.isDraggable) return;
    CGFloat moveDist = hypot(screenPt.x - self.mouseDownScreenPt.x, screenPt.y - self.mouseDownScreenPt.y);
    if (!self.draggedTile && moveDist >= 6.0) {
        [self cancelLongPressMenuTimer];
        // Dragging the app icon of an expanded inline widget pill (Messages / Calendar / Weather)
        // smoothly promotes & drags the entire Liquid Glass capsule anywhere across the Dock!
        DKDraggedWidgetPill hostedPill = [self expandedWidgetPillForTile:self.pressedTile];
        if (hostedPill != DKDraggedWidgetPillNone) {
            [self promoteAndBeginDraggingWidgetPill:hostedPill atScreenPoint:screenPt];
            [self updateDraggedWidgetPillAtScreenPoint:screenPt];
            return;
        }
        [self beginDraggingTile:self.pressedTile atScreenPoint:screenPt];
    }

    if (self.draggedTile) {
        [self moveTileDragWindowToScreenPoint:screenPt];
        [self updateDraggedTileBadgeAtScreenPoint:screenPt modifierFlags:event.modifierFlags];

        double nowSec = CACurrentMediaTime();
        double dt = nowSec - self.lastDragTimestampSec;
        if (dt >= 0.002) {
            CGFloat instSpeed = hypot(screenPt.x - self.lastDragScreenPt.x, screenPt.y - self.lastDragScreenPt.y) / (CGFloat)dt;
            self.smoothedDragSpeed = self.smoothedDragSpeed * 0.60 + MIN(instSpeed, 2500.0) * 0.40;
            self.lastDragScreenPt = screenPt;
            self.lastDragTimestampSec = nowSec;
        }

        // Determine if cursor is over Trash -> native Dock.app TrashRemoveFromDock (NEVER App Group merge!)
        NSPoint localPt = [self.dockWindow convertPointFromScreen:screenPt];
        if (!self.draggingWidgetAttachedTile && self.draggedTile.isRemovable && [self isLocalPointInTrashDropZone:localPt]) {
            [self clearDragMergeCandidate];
            BOOL cmdHeld = ((event.modifierFlags & NSEventModifierFlagCommand) != 0);
            BOOL canTrashFile = cmdHeld && self.draggedTile.path.length > 0 &&
                ![DKActions isProtectedTrashURL:[NSURL fileURLWithPath:self.draggedTile.path]];
            [self setTrashDropTargetActive:YES isInternalDrag:YES commandHeld:canTrashFile];
            return;
        } else if (self.internalDragOverTrash) {
            [self setTrashDropTargetActive:NO isInternalDrag:YES commandHeld:NO];
        }

        // Determine if cursor is still close to bar -> velocity-gated merge-to-group or buttery steady-state reorder
        DKFloatRect ff = self.lastLayout.floorFrame;
        NSRect floorRect = NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
        NSRect reorderZone = NSInsetRect(floorRect, -64.0, -64.0);
        if (NSPointInRect(screenPt, reorderZone)) {
            // Only engage iOS-style folder merge pocket when the user slows down intentionally (<= 145 pt/s)
            // or is already dwelling on a candidate; normal across-Dock drag glides effortlessly without snagging!
            BOOL allowMerge = (self.smoothedDragSpeed <= 145.0 || self.mergeTargetTile != nil);
            DKTile *mergeCand = allowMerge ? [self mergeCandidateForDraggedTile:self.draggedTile atLocalPoint:localPt] : nil;
            if (mergeCand) {
                if (mergeCand != self.pendingMergeCandidate) {
                    [self clearDragMergeCandidate];
                    self.pendingMergeCandidate = mergeCand;
                    NSTimeInterval dwell = (mergeCand.kind == DKTileKindAppGroup) ? 0.12 : 0.24;
                    __weak typeof(self) weakSelf = self;
                    __weak DKTile *weakCand = mergeCand;
                    self.mergeDwellTimer = [NSTimer scheduledTimerWithTimeInterval:dwell repeats:NO block:^(NSTimer * _Nonnull timer) {
                        (void)timer;
                        __strong typeof(weakSelf) s = weakSelf;
                        DKTile *c = weakCand;
                        if (!s || !c || !s.draggedTile || s.pendingMergeCandidate != c) return;
                        s.mergeDwellTimer = nil;
                        s.mergeTargetTile = c;
                        c.layer.mergeTargetHighlighted = YES;
                        if (s.tileDragWindow) {
                            s.tileDragWindow.alphaValue = 0.86;
                        }
                        [s relayoutImmediate];
                    }];
                }
            } else {
                [self clearDragMergeCandidate];
                NSArray<DKTile *> *tiles = self.model.allTiles;
                NSUInteger count = tiles.count;
                NSUInteger curIdx = [tiles indexOfObjectIdenticalTo:self.draggedTile];
                if (curIdx != NSNotFound && count >= 2) {
                    // Determine exact reorderable section range [minIdx .. maxIdx] so dragged tiles
                    // never fight separators or bounce against out-of-section indices!
                    NSUInteger minIdx = 1;
                    NSUInteger maxIdx = count - 1;
                    if ([self.model tileIsInAppsSection:self.draggedTile] ||
                        self.draggedTile.kind == DKTileKindApplication ||
                        self.draggedTile.kind == DKTileKindRecentApp ||
                        self.draggedTile.kind == DKTileKindAppGroup) {
                        NSUInteger sepIdx = [tiles indexOfObjectIdenticalTo:(self.model.recentSeparatorTile ?: self.model.mainSeparatorTile)];
                        minIdx = 1;
                        maxIdx = (sepIdx != NSNotFound && sepIdx > 1) ? (sepIdx - 1) : (count > 2 ? count - 2 : 1);
                        if (curIdx > maxIdx) {
                            // Running unpinned / recent app being dragged into pinned section -> pin immediately!
                            [self.model moveTile:self.draggedTile toOverallIndex:maxIdx];
                            tiles = self.model.allTiles;
                            count = tiles.count;
                            curIdx = [tiles indexOfObjectIdenticalTo:self.draggedTile];
                            sepIdx = [tiles indexOfObjectIdenticalTo:(self.model.recentSeparatorTile ?: self.model.mainSeparatorTile)];
                            maxIdx = (sepIdx != NSNotFound && sepIdx > 1) ? (sepIdx - 1) : (count > 2 ? count - 2 : 1);
                        }
                    } else {
                        NSUInteger mainSep = [tiles indexOfObjectIdenticalTo:self.model.mainSeparatorTile];
                        minIdx = (mainSep != NSNotFound) ? (mainSep + 1) : 1;
                        maxIdx = (count > 1) ? (count - 2) : 1; // keep before Trash
                    }

                    if (curIdx != NSNotFound && minIdx <= maxIdx && maxIdx < count && curIdx >= minIdx && curIdx <= maxIdx) {
                        BOOL isHoriz = (self.model.preferences.orientation == DKOrientationBottom);
                        CGFloat pointerPrimary = isHoriz ? localPt.x : localPt.y;
                        BOOL primaryInc = (self.lastSteadyTileCenters.length == count * sizeof(CGFloat)) ? self.lastSteadyPrimaryIncreasing : isHoriz;
                        CGFloat effTile = MAX(24.0, (CGFloat)self.lastLayout.tileSize);
                        CGFloat hyst = MAX(5.0, effTile * 0.14);

                        const CGFloat *centers = self.lastSteadyTileCenters.bytes;
                        CGFloat *fallback = NULL;
                        if (self.lastSteadyTileCenters.length != count * sizeof(CGFloat)) {
                            fallback = calloc(count, sizeof(*fallback));
                            for (NSUInteger i = 0; fallback && i < count; ++i) {
                                fallback[i] = isHoriz ? CGRectGetMidX(tiles[i].currentFrame) : CGRectGetMidY(tiles[i].currentFrame);
                            }
                            centers = fallback;
                        }
                        if (centers) {
                            NSUInteger targetIdx = [DKDockBarController steadyDragReorderTargetIndexForCurrentIndex:curIdx
                                                                                                      pointerPrimary:pointerPrimary
                                                                                                         slotCenters:centers
                                                                                                               count:count
                                                                                                            minIndex:minIdx
                                                                                                            maxIndex:maxIdx
                                                                                                          hysteresis:hyst
                                                                                                   primaryIncreasing:primaryInc];
                            free(fallback);
                            if (targetIdx != curIdx) {
                                [self.model moveTile:self.draggedTile toOverallIndex:targetIdx];
                            }
                        }
                    }
                }
            }
        } else {
            [self clearDragMergeCandidate];
        }
    }
}

- (void)dockViewMouseUp:(NSEvent *)event {
    [self cancelLongPressMenuTimer];
    self.mouseDownEvent = nil;
    NSPoint localPt = event.locationInWindow;
    NSPoint screenPt = [self.dockWindow convertPointToScreen:localPt];

    if (self.longPressMenuOpened) {
        self.longPressMenuOpened = NO;
        [self syncDockWindowMouseCaptureForScreenPoint:NSEvent.mouseLocation];
        return;
    }

    if (self.scrubbingBezelHUD) {
        self.scrubbingBezelHUD = NO;
        [self.bezelHUDLayer trackBarAtLocalPoint:CGPointMake(event.locationInWindow.x - self.bezelHUDCurrentFrame.origin.x,
            event.locationInWindow.y - self.bezelHUDCurrentFrame.origin.y) dragging:NO];
        [self scheduleBezelHUDDismissAfterDelay:MAX(0.8, self.bezelHUDDismissDelay)];
        [self wakeupAnimationLoop];
        [self syncDockWindowMouseCaptureForScreenPoint:NSEvent.mouseLocation];
        return;
    }

    if (self.draggedWidgetPill != DKDraggedWidgetPillNone) {
        self.draggedWidgetPill = DKDraggedWidgetPillNone;
        [self teardownTileDragWindow];
        [NSCursor.arrowCursor set];
        [self.model.preferences save];
        [self relayoutImmediate];
        [self reconcilePointerAtScreenPoint:screenPt];
        return;
    }

    if (self.messagesPillBodyPressed) {
        self.messagesPillBodyPressed = NO;
        if (self.messagesPillSpringPos > 0.35 && !CGRectIsEmpty(self.messagesPillLayer.frame)) {
            CGPoint pillLocal = CGPointMake(localPt.x - self.messagesPillLayer.frame.origin.x,
                                            localPt.y - self.messagesPillLayer.frame.origin.y);
            if ([self.messagesPillLayer containsIconHitLocalPoint:pillLocal]) {
                DKTile *msgTile = [self.model tileForBundleIdentifier:@"com.apple.MobileSMS"];
                if (msgTile) {
                    [self.actions performPrimaryActionForTile:msgTile modifierFlags:event.modifierFlags];
                } else {
                    NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.MobileSMS"];
                    if (u) [NSWorkspace.sharedWorkspace openApplicationAtURL:u configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
                }
            }
        }
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.miniPlayerPressedRegion != DKMiniPlayerHitNone) {
        DKMiniPlayerHitRegion pressedReg = self.miniPlayerPressedRegion;
        self.miniPlayerPressedRegion = DKMiniPlayerHitNone;
        self.miniPlayerLayer.pressedRegion = DKMiniPlayerHitNone;

        if (self.miniPlayerSpringPos > 0.35 && NSPointInRect(localPt, NSInsetRect(self.miniPlayerCurrentFrame, -6.0, -6.0))) {
            CGPoint mpLocal = CGPointMake(localPt.x - self.miniPlayerCurrentFrame.origin.x,
                                          localPt.y - self.miniPlayerCurrentFrame.origin.y);
            if (pressedReg == DKMiniPlayerHitProgressBar) {
                DKNowPlayingSnapshot *snap = self.nowPlayingMonitor.currentSnapshot;
                if (snap && snap.duration > 0.5) {
                    double frac = [self.miniPlayerLayer progressFractionAtLocalPoint:mpLocal];
                    [self.nowPlayingMonitor seekToSeconds:frac * snap.duration];
                }
                [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
                return;
            }
            DKMiniPlayerHitRegion upReg = [self.miniPlayerLayer hitRegionAtLocalPoint:mpLocal];
            if (upReg == pressedReg) {
                if (pressedReg == DKMiniPlayerHitPrevious) {
                    [self.nowPlayingMonitor sendCommand:DKMediaCommandPreviousTrack];
                } else if (pressedReg == DKMiniPlayerHitPlayPause) {
                    [self.nowPlayingMonitor sendCommand:DKMediaCommandTogglePlayPause];
                } else if (pressedReg == DKMiniPlayerHitNext) {
                    [self.nowPlayingMonitor sendCommand:DKMediaCommandNextTrack];
                } else if (pressedReg == DKMiniPlayerHitLike) {
                    [self.nowPlayingMonitor toggleFavorite];
                    [self relayoutImmediate];
                    [self wakeupAnimationLoop];
                } else if (pressedReg == DKMiniPlayerHitArtwork) {
                    [self.nowPlayingMonitor activateSourceApplication];
                }
            }
        }
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.pressedMessagesAvatarIndex >= 0) {
        NSInteger pressedAv = self.pressedMessagesAvatarIndex;
        self.pressedMessagesAvatarIndex = -1;
        self.messagesPillLayer.pressedAvatarIndex = -1;
        if (self.messagesPillSpringPos > 0.35 && !CGRectIsEmpty(self.messagesPillLayer.frame)) {
            CGPoint pillLocal = CGPointMake(localPt.x - self.messagesPillLayer.frame.origin.x,
                                            localPt.y - self.messagesPillLayer.frame.origin.y);
            NSInteger upAv = [self.messagesPillLayer avatarIndexAtLocalPoint:pillLocal];
            if (upAv == pressedAv && (NSUInteger)upAv < self.messagesPillLayer.threads.count) {
                [self.messagesMonitor openConversationForThread:self.messagesPillLayer.threads[(NSUInteger)upAv]];
            }
        }
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.calendarPillPressed) {
        self.calendarPillPressed = NO;
        self.calendarPillLayer.pressed = NO;
        if (self.calendarPillSpringPos > 0.35 && !CGRectIsEmpty(self.calendarPillLayer.frame)) {
            CGPoint calLocal = CGPointMake(localPt.x - self.calendarPillLayer.frame.origin.x,
                                           localPt.y - self.calendarPillLayer.frame.origin.y);
            if ([self.calendarPillLayer containsIconHitLocalPoint:calLocal]) {
                DKTile *calTile = [self.model tileForBundleIdentifier:@"com.apple.iCal"];
                if (calTile) {
                    [self.actions performPrimaryActionForTile:calTile modifierFlags:event.modifierFlags];
                } else {
                    NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.iCal"];
                    if (u) [NSWorkspace.sharedWorkspace openApplicationAtURL:u configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
                }
            } else if ([self.calendarPillLayer containsContentHitLocalPoint:calLocal]) {
                if (![DKCalendarPeekController hasCalendarAccess] && !self.calendarPeekController.hasInjectedTestEvents) {
                    __weak typeof(self) weakSelf = self;
                    [DKCalendarPeekController requestCalendarAccessWithCompletion:^(BOOL granted) {
                        __strong typeof(weakSelf) s = weakSelf;
                        if (!s) return;
                        [s syncCalendarWidgetState];
                        if (granted) {
                            [s.calendarPeekController refreshTodayEventsNow];
                        }
                    }];
                } else if (self.calendarPillLayer.activeEvent.meetingURL) {
                    [self.calendarPeekController openEventItem:self.calendarPillLayer.activeEvent];
                } else if (self.calendarPeekController.isVisible) {
                    [self.calendarPeekController dismissAnimated:YES];
                } else {
                    NSRect winF = self.dockWindow.frame;
                    NSRect pillScr = NSOffsetRect(NSRectFromCGRect(self.calendarPillCurrentFrame), winF.origin.x, winF.origin.y);
                    [self presentCalendarPeekAtScreenRect:pillScr tile:[self.model tileForBundleIdentifier:@"com.apple.iCal"]];
                }
            }
        }
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.weatherPillPressed) {
        self.weatherPillPressed = NO;
        self.weatherPillLayer.pressed = NO;
        if (self.weatherPillSpringPos > 0.35 && !CGRectIsEmpty(self.weatherPillLayer.frame)) {
            CGPoint wLocal = CGPointMake(localPt.x - self.weatherPillLayer.frame.origin.x,
                                         localPt.y - self.weatherPillLayer.frame.origin.y);
            if ([self.weatherPillLayer containsContentHitLocalPoint:wLocal]) {
                if (self.weatherPeekController.isVisible) {
                    [self.weatherPeekController dismissAnimated:YES];
                } else {
                    NSRect winF = self.dockWindow.frame;
                    NSRect pillScr = NSOffsetRect(NSRectFromCGRect(self.weatherPillCurrentFrame), winF.origin.x, winF.origin.y);
                    [self presentWeatherPeekAtScreenRect:pillScr tile:[self.model tileForBundleIdentifier:@"com.apple.weather"]];
                }
            }
        }
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.draggingSeparatorResize) {
        self.draggingSeparatorResize = NO;
        [self.model.preferences save];
        [NSCursor.arrowCursor set];
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        [self reconcilePointerAtScreenPoint:screenPt];
        return;
    }

    DKTile *pressed = self.pressedTile;
    self.pressedTile = nil;

    if (pressed) {
        [pressed.layer setPressedDimmed:NO animated:YES];
        if (self.reflectionLayer) [self wakeupAnimationLoop];
        if (pressed.identifier) self.iconGlassViews[pressed.identifier].appIconPressed = NO;
        if (self.model.preferences.enablePressScale) {
            [pressed endPressScaleAtMs:CACurrentMediaTime() * 1000.0];
            [self wakeupAnimationLoop];
        }
    }

    if (self.draggedTile) {
        DKTile *dragged = self.draggedTile;
        DKTile *mergeTarget = self.mergeTargetTile;
        BOOL wasWidgetPillDrag = self.draggingWidgetAttachedTile;
        BOOL droppedOnTrash = (!wasWidgetPillDrag && dragged.isRemovable &&
                               (self.internalDragOverTrash || [self isLocalPointInTrashDropZone:localPt]));
        self.draggedTile = nil;
        self.draggingWidgetAttachedTile = NO;
        [self setTrashDropTargetActive:NO isInternalDrag:YES commandHeld:NO];
        [self clearDragMergeCandidate];
        [self teardownTileDragWindow];

        // Dropped an internal Dock tile directly onto Trash:
        // Exact Dock.app 14-27 internalDragDroppedOnTrash -> TrashRemoveFromDock (removes from Dock with Poof;
        // Cmd+Drop on a non-system file/app additionally moves the real item to Trash). NEVER groups with Trash!
        if (droppedOnTrash) {
            BOOL cmdHeld = ((event.modifierFlags & NSEventModifierFlagCommand) != 0);
            BOOL optHeld = ((event.modifierFlags & NSEventModifierFlagOption) != 0);
            NSString *itemPath = dragged.path;
            if (dragged.kind == DKTileKindAppGroup && optHeld) {
                [self.model ungroupTileToDock:dragged];
            } else if ([self.model removeTile:dragged]) {
                if (cmdHeld && itemPath.length > 0 && self.model.trashTile) {
                    NSURL *u = [NSURL fileURLWithPath:itemPath];
                    if (![DKActions isProtectedTrashURL:u]) {
                        [self.actions handleFileDrop:@[u] ontoTile:self.model.trashTile confirmTrash:NO];
                    } else {
                        DKShowPoofAtScreenPoint(screenPt);
                    }
                } else {
                    DKShowPoofAtScreenPoint(screenPt);
                }
            }
            [self relayoutImmediate];
            [self reconcilePointerAtScreenPoint:screenPt];
            return;
        }

        // iOS-style Drag-to-Group merge when dropped onto a glowing target tile/group (never for widget pills or Trash)
        if (!wasWidgetPillDrag && mergeTarget && mergeTarget != dragged && mergeTarget.kind != DKTileKindTrash) {
            DKTile *mergedGroup = [self.model mergeTile:dragged intoTargetTile:mergeTarget];
            if (mergedGroup) {
                [mergedGroup beginPressScaleAtMs:CACurrentMediaTime() * 1000.0];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(95 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                    [mergedGroup endPressScaleAtMs:CACurrentMediaTime() * 1000.0];
                });
                [self wakeupAnimationLoop];
                [self relayoutImmediate];
                return;
            }
        }

        // If dragged far enough from the Dock floor, remove with Poof (never delete an active widget pill)
        DKFloatRect ff = self.lastLayout.floorFrame;
        NSRect floorRect = NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
        NSRect keepZone = NSInsetRect(floorRect, -110.0, -110.0);
        if (!wasWidgetPillDrag && !NSPointInRect(screenPt, keepZone) && dragged.isRemovable) {
            BOOL optHeld = ((event.modifierFlags & NSEventModifierFlagOption) != 0);
            if (dragged.kind == DKTileKindAppGroup && optHeld) {
                [self.model ungroupTileToDock:dragged];
            } else if ([self.model removeTile:dragged]) {
                DKShowPoofAtScreenPoint(screenPt);
            }
        }
        [self relayoutImmediate];
        [self reconcilePointerAtScreenPoint:screenPt];
        return;
    }

    // Normal click on the same tile
    if (pressed && NSPointInRect(localPt, NSInsetRect(pressed.currentFrame, -6.0, -6.0))) {
        [self.actions performPrimaryActionForTile:pressed modifierFlags:event.modifierFlags];
    }
    [self syncDockWindowMouseCaptureForScreenPoint:NSEvent.mouseLocation];
}

- (void)presentMenu:(NSMenu *)menu relativeToAnchorRect:(NSRect)anchorRect fallbackEvent:(NSEvent *)event {
    DKOrientation o = self.model.preferences.orientation;
    SEL beakSel = NSSelectorFromString(@"_popUpMenuRelativeToRect:inView:preferredEdge:");
    NSMethodSignature *signature = [menu respondsToSelector:beakSel]
        ? [menu methodSignatureForSelector:beakSel] : nil;
    if (!NSIsEmptyRect(anchorRect) && signature.numberOfArguments == 5 &&
        strcmp([signature getArgumentTypeAtIndex:2], @encode(NSRect)) == 0 &&
        strcmp([signature getArgumentTypeAtIndex:3], @encode(id)) == 0 &&
        strcmp([signature getArgumentTypeAtIndex:4], @encode(NSRectEdge)) == 0 &&
        strcmp(signature.methodReturnType, @encode(BOOL)) == 0) {
        // Exact macOS 27 native _NSPopupMenuWindowPopoverFrame speech-bubble menu with rounded pointer beak!
        NSRectEdge edge = NSRectEdgeMaxY;
        NSRect padded = anchorRect;
        if (o == DKOrientationBottom) {
            edge = NSRectEdgeMaxY;
            padded = NSInsetRect(anchorRect, 0.0, -4.0);
        } else if (o == DKOrientationLeft) {
            edge = NSRectEdgeMaxX;
            padded = NSInsetRect(anchorRect, -4.0, 0.0);
        } else {
            edge = NSRectEdgeMinX;
            padded = NSInsetRect(anchorRect, -4.0, 0.0);
        }
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
        invocation.selector = beakSel;
        NSView * __unsafe_unretained hostView = self.hostView;
        [invocation setArgument:&padded atIndex:2];
        [invocation setArgument:&hostView atIndex:3];
        [invocation setArgument:&edge atIndex:4];
        [invocation invokeWithTarget:menu];
        return;
    }

    NSSize msz = menu.size;
    if (!NSIsEmptyRect(anchorRect) && msz.height > 10.0) {
        NSRect winF = self.dockWindow.frame;
        NSRect scrF = (self.dockWindow.screen ?: NSScreen.mainScreen).visibleFrame;
        NSPoint anchor = event ? event.locationInWindow : NSMakePoint(NSMidX(anchorRect), NSMidY(anchorRect));
        if (o == DKOrientationBottom) {
            CGFloat sx = round(winF.origin.x + NSMidX(anchorRect) - msz.width * 0.5);
            if (sx < scrF.origin.x + 8.0) sx = scrF.origin.x + 8.0;
            if (sx + msz.width > NSMaxX(scrF) - 8.0) sx = NSMaxX(scrF) - 8.0 - msz.width;
            anchor = NSMakePoint(sx - winF.origin.x, round(NSMaxY(anchorRect) + 8.0));
        } else if (o == DKOrientationLeft) {
            CGFloat sy = round(winF.origin.y + NSMidY(anchorRect) - msz.height * 0.5);
            if (sy < scrF.origin.y + 8.0) sy = scrF.origin.y + 8.0;
            if (sy + msz.height > NSMaxY(scrF) - 8.0) sy = NSMaxY(scrF) - 8.0 - msz.height;
            anchor = NSMakePoint(round(NSMaxX(anchorRect) + 10.0), sy - winF.origin.y);
        } else {
            CGFloat sy = round(winF.origin.y + NSMidY(anchorRect) - msz.height * 0.5);
            if (sy < scrF.origin.y + 8.0) sy = scrF.origin.y + 8.0;
            if (sy + msz.height > NSMaxY(scrF) - 8.0) sy = NSMaxY(scrF) - 8.0 - msz.height;
            anchor = NSMakePoint(round(NSMinX(anchorRect) - 10.0 - msz.width), sy - winF.origin.y);
        }
        [menu popUpMenuPositioningItem:nil atLocation:anchor inView:self.hostView];
    } else if (event) {
        [NSMenu popUpContextMenu:menu withEvent:event forView:self.hostView];
    }
}

- (void)dockViewRightMouseDown:(NSEvent *)event {
    if (self.keyboardFocusActive) [self clearKeyboardFocus];
    [self cancelLongPressMenuTimer];
    NSPoint localPt = event.locationInWindow;
    NSPoint screenPt = [self.dockWindow convertPointToScreen:localPt];
    BOOL inMiniPlayer = (self.miniPlayerSpringPos > 0.35 && NSPointInRect(localPt, self.miniPlayerCurrentFrame));
    DKTile *hit = inMiniPlayer ? nil : [self tileAtLocalPoint:localPt];
    if (!inMiniPlayer && !hit) {
        if (self.calendarPillSpringPos > 0.35 && !CGRectIsEmpty(self.calendarPillLayer.frame) &&
            CGRectContainsPoint(self.calendarPillLayer.frame, localPt)) {
            hit = [self.model tileForBundleIdentifier:@"com.apple.iCal"];
        } else if (self.messagesPillSpringPos > 0.35 && !CGRectIsEmpty(self.messagesPillLayer.frame) &&
                   CGRectContainsPoint(self.messagesPillLayer.frame, localPt)) {
            hit = [self.model tileForBundleIdentifier:@"com.apple.MobileSMS"];
        } else if (self.weatherPillSpringPos > 0.35 && !CGRectIsEmpty(self.weatherPillLayer.frame) &&
                   CGRectContainsPoint(self.weatherPillLayer.frame, localPt)) {
            hit = [self.model tileForBundleIdentifier:@"com.apple.weather"];
        }
    }
    // Shift + Right-Click invokes Tier 2 on-demand hidden native Dock menu merge (0% flash on normal right-click!)
    BOOL includeHidden = ((event.modifierFlags & NSEventModifierFlagShift) != 0);
    [self presentContextMenuForTile:hit
                       inMiniPlayer:inMiniPlayer
                      atScreenPoint:screenPt
                           localPt:localPt
                      fallbackEvent:event
         includeHiddenNativeActions:includeHidden];
}

- (void)dockViewScrollWheel:(NSEvent *)event {
    if (self.contextMenuOpen) return;
    NSEventPhase phase = event.phase;
    BOOL isTrackpad = (phase != NSEventPhaseNone || event.momentumPhase != NSEventPhaseNone);

    if (phase == NSEventPhaseMayBegin || phase == NSEventPhaseBegan) {
        self.scrollToOpenAccumDelta = 0.0;
        self.scrollToOpenTriggered = NO;
    }

    // 1. Exact Dock.app scroll-to-open gesture: intentional swipe/scroll away from Dock edge
    //    triggers App Exposé on running apps, opens Folder Stacks, or opens App Groups.
    if (!self.scrollToOpenTriggered && event.momentumPhase == NSEventPhaseNone) {
        DKOrientation orient = self.model.preferences.orientation;
        CGFloat rawDelta = (orient == DKOrientationBottom)
            ? event.scrollingDeltaY
            : ((orient == DKOrientationLeft) ? event.scrollingDeltaX : -event.scrollingDeltaX);
        // Trackpad natural scroll ("directionInvertedFromDevice"): upward finger swipe produces negative Y
        // (non-inverted produces positive Y); accept strong upward swipe cleanly along open normal.
        CGFloat openAxisDelta = event.isDirectionInvertedFromDevice ? -rawDelta : rawDelta;
        if (!event.hasPreciseScrollingDeltas) {
            openAxisDelta *= 10.0;
        }
        if (openAxisDelta > 0.0) {
            self.scrollToOpenAccumDelta += openAxisDelta;
        } else if (openAxisDelta < -4.0) {
            self.scrollToOpenAccumDelta = 0.0;
        }
        double nowSec = CACurrentMediaTime();
        CGFloat threshold = isTrackpad ? 26.0 : 18.0;
        if (self.scrollToOpenAccumDelta >= threshold && (nowSec - self.scrollToOpenLastTriggerSec) > 0.45) {
            DKTile *hit = [self tileAtLocalPoint:event.locationInWindow];
            if (hit) {
                if (hit.kind == DKTileKindFolder) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self actions:self.actions didRequestShowFolderStack:hit];
                    return;
                } else if (hit.kind == DKTileKindAppGroup) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self actions:self.actions didRequestShowAppGroup:hit];
                    return;
                } else if ([self isCalendarTile:hit]) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self presentCalendarPeekForTile:hit];
                    return;
                } else if ([self isWeatherTile:hit]) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self presentWeatherPeekForTile:hit];
                    return;
                } else if (hit.kind == DKTileKindApplication && hit.running && !hit.notResponding) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self.actions executeCommand:DKMenuCommandShowAllWindows forTile:hit];
                    return;
                }
            }
        }
    }

    // 2. Preserve 1:1 two-finger touch magnification freeze
    if (phase == NSEventPhaseMayBegin || phase == NSEventPhaseBegan || phase == NSEventPhaseChanged) {
        if (!self.twoFingerTouchActive) {
            NSPoint screenPt = [self.dockWindow convertPointToScreen:event.locationInWindow];
            self.twoFingerTouchActive = YES;
            [self freezeFisheyeInPlaceAtScreenPoint:screenPt];
            [self relayoutImmediate];
        }
        // Reset safety timeout so a swallowed NSEventPhaseCancelled never leaves the Dock stuck frozen
        [self.twoFingerSafetyTimer invalidate];
        __weak typeof(self) weakSelf = self;
        self.twoFingerSafetyTimer = [NSTimer scheduledTimerWithTimeInterval:0.85 repeats:NO block:^(NSTimer * _Nonnull timer) {
            (void)timer;
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s.twoFingerSafetyTimer = nil;
            if (s.twoFingerTouchActive) {
                s.twoFingerTouchActive = NO;
                if (!s.isMagnificationFrozen) {
                    [s reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
                }
            }
        }];
    } else if (phase == NSEventPhaseEnded || phase == NSEventPhaseCancelled) {
        self.scrollToOpenAccumDelta = 0.0;
        self.scrollToOpenTriggered = NO;
        [self.twoFingerSafetyTimer invalidate];
        self.twoFingerSafetyTimer = nil;
        if (self.twoFingerTouchActive) {
            self.twoFingerTouchActive = NO;
            if (!self.isMagnificationFrozen) {
                [self reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
            }
        }
    }
}

#pragma mark - External Drag and Drop (NSDraggingDestination)

- (void)setExternalDragHighlightTileInternal:(nullable DKTile *)tile {
    if (self.externalDragHighlightTile == tile) return;
    if (self.externalDragHighlightTile) {
        self.externalDragHighlightTile.layer.mergeTargetHighlighted = NO;
    }
    self.externalDragHighlightTile = tile;
    if (tile) {
        tile.layer.mergeTargetHighlighted = YES;
    }
}

- (void)setExternalDragGapOpen:(BOOL)open atIndex:(NSUInteger)index {
    if (open) {
        self.externalDragGapActive = YES;
        self.externalDragGapIndex = index;
        self.externalDragGapTarget = 1.0;
    } else {
        self.externalDragGapTarget = 0.0;
    }
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        self.externalDragGapSpringPos = self.externalDragGapTarget;
        self.externalDragGapSpringVel = 0.0;
        if (!open) self.externalDragGapActive = NO;
    } else {
        [self wakeupAnimationLoop];
    }
}

- (void)clearExternalDragVisualState {
    [self setExternalDragHighlightTileInternal:nil];
    [self setTrashDropTargetActive:NO isInternalDrag:NO commandHeld:NO];
    [self setExternalDragGapOpen:NO atIndex:0];
}

- (NSArray<NSURL *> *)fileURLsFromDraggingInfo:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = sender.draggingPasteboard;
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]] options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    return urls ?: @[];
}

- (nullable NSURL *)webURLFromDraggingInfo:(id<NSDraggingInfo>)sender outTitle:(NSString * _Nullable * _Nullable)outTitle {
    if (outTitle) *outTitle = nil;
    NSPasteboard *pb = sender.draggingPasteboard;
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]] options:nil];
    for (NSURL *u in urls) {
        if (!u.isFileURL) {
            NSString *scheme = u.scheme.lowercaseString;
            if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
                if (outTitle) {
                    NSString *t = [pb stringForType:@"public.url-name"];
                    if (t.length == 0) t = [pb stringForType:NSPasteboardTypeString];
                    if ([t isEqualToString:u.absoluteString]) t = nil;
                    *outTitle = t;
                }
                return u;
            }
        }
    }
    return nil;
}

- (NSUInteger)externalPinIndexForLocalPoint:(NSPoint)localPt inAppsSection:(BOOL)inApps {
    NSArray<DKTile *> *tiles = self.model.allTiles;
    DKOrientation orient = self.model.preferences.orientation;
    NSRange range = inApps ? [self.model appsSectionRange] : [self.model othersSectionRange];
    NSUInteger minIdx = range.location;
    NSUInteger maxIdx = range.location + range.length;
    if (maxIdx > tiles.count) maxIdx = tiles.count;
    if (minIdx > maxIdx) minIdx = maxIdx;

    NSUInteger insertIdx = maxIdx;
    for (NSUInteger i = minIdx; i < maxIdx; ++i) {
        NSRect f = tiles[i].currentFrame;
        if (NSIsEmptyRect(f)) continue;
        if (orient == DKOrientationBottom) {
            if (NSMidX(f) > localPt.x) {
                insertIdx = i;
                break;
            }
        } else {
            // Vertical docks lay out index 0 at the TOP (highest AppKit Y) downward
            if (NSMidY(f) < localPt.y) {
                insertIdx = i;
                break;
            }
        }
    }
    return insertIdx;
}

- (nullable DKTile *)dropTargetTileForFileURLs:(NSArray<NSURL *> *)urls
                                  atLocalPoint:(NSPoint)localPt
                                 allAppBundles:(BOOL)allApps
                                    allVolumes:(BOOL)allVolumes {
    // Check Trash FIRST with generous Fitts's-Law end-cap hit zone so dragging ANY file, folder,
    // removable volume, OR .app bundle from Finder/Applications onto Trash ALWAYS hits Trash
    // (never falls through to pinning or App Group merging!).
    if ([self isLocalPointInTrashDropZone:localPt] && self.model.trashTile) {
        return self.model.trashTile;
    }

    DKTile *hit = [self tileAtLocalPoint:localPt];
    if (!hit || !hit.acceptsFileDrop) return nil;

    if (hit.kind == DKTileKindTrash) {
        return hit;
    }

    // Dragging an .app bundle over the Dock should ALWAYS pin into the Apps section (never open an app with another app!)
    if (allApps) {
        return nil;
    }

    // Only accept file drop onto a Folder or App when hovering its inner pocket (outer edges part to pin!)
    NSRect f = hit.currentFrame;
    NSRect dropPocket = NSInsetRect(f, f.size.width * 0.18, f.size.height * 0.14);
    if (!NSPointInRect(localPt, dropPocket)) {
        return nil;
    }

    if (hit.kind == DKTileKindFolder) {
        return allVolumes ? nil : hit;
    }

    if (hit.kind == DKTileKindApplication || hit.kind == DKTileKindRecentApp) {
        // Exact Dock.app behavior: accept if app supports file UTType OR user holds Cmd+Option to force-open!
        NSEventModifierFlags mods = NSEvent.modifierFlags;
        BOOL forceOpen = ((mods & (NSEventModifierFlagCommand | NSEventModifierFlagOption)) ==
                          (NSEventModifierFlagCommand | NSEventModifierFlagOption));
        if (forceOpen) return hit;

        NSURL *appURL = (hit.path.length > 0)
            ? [NSURL fileURLWithPath:hit.path]
            : (hit.bundleIdentifier.length > 0 ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:hit.bundleIdentifier] : nil);
        if (appURL && [DKActions applicationAtURL:appURL canOpenFileURLs:urls]) {
            return hit;
        }
    }
    return nil;
}

- (NSDragOperation)dockViewDraggingUpdated:(id<NSDraggingInfo>)sender {
    NSPoint localPt = sender.draggingLocation;
    NSPoint screenPt = [self.dockWindow convertPointToScreen:localPt];
    if ([self effectiveAutoHideEnabled] && !self.autoHideRevealed) {
        [self startAutoShow];
    }
    [self dockViewMouseMovedAtScreenPoint:screenPt];

    NSArray<NSURL *> *urls = [self fileURLsFromDraggingInfo:sender];
    NSString *webTitle = nil;
    NSURL *webURL = (urls.count == 0) ? [self webURLFromDraggingInfo:sender outTitle:&webTitle] : nil;

    if (urls.count == 0 && !webURL) {
        [self cancelSpringLoading];
        [self clearExternalDragVisualState];
        [self setTrashShowingEjectState:NO];
        return NSDragOperationNone;
    }

    // Web URL drag -> live gap preview in Others section (creates DKTileKindURL)
    if (webURL) {
        [self cancelSpringLoading];
        [self setTrashShowingEjectState:NO];
        [self setExternalDragHighlightTileInternal:nil];
        NSUInteger gapIdx = [self externalPinIndexForLocalPoint:localPt inAppsSection:NO];
        [self setExternalDragGapOpen:YES atIndex:gapIdx];
        [self relayoutImmediate];
        return NSDragOperationCopy;
    }

    [self.dropShelfController notifyExternalFileDragNearDock];

    BOOL allVolumes = YES;
    BOOL allApps = YES;
    for (NSURL *u in urls) {
        if (![DKActions isRemovableVolumeURL:u]) allVolumes = NO;
        if (![u.pathExtension.lowercaseString isEqualToString:@"app"]) allApps = NO;
    }
    [self setTrashShowingEjectState:allVolumes];

    DKTile *dropTarget = [self dropTargetTileForFileURLs:urls
                                            atLocalPoint:localPt
                                           allAppBundles:allApps
                                              allVolumes:allVolumes];
    [self updateSpringLoadingForTile:dropTarget atScreenPoint:screenPt];

    // Check live Spacebar press during drag (Dock.app 0x10006d280 CGSInputModifierKeyState)
    if (dropTarget && self.springTargetTile == dropTarget && CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, 49)) {
        [self triggerSpringActionImmediately];
    }

    if (dropTarget) {
        [self setExternalDragGapOpen:NO atIndex:0];
        if (dropTarget.kind == DKTileKindTrash) {
            // Native Dock.app Trash feedback (darken + "Move to Trash"/"Eject" tooltip, ZERO App Group merge halo!)
            [self setExternalDragHighlightTileInternal:nil];
            [self setTrashDropTargetActive:YES isInternalDrag:NO commandHeld:NO];
            [self relayoutImmediate];
            return allVolumes ? NSDragOperationMove : NSDragOperationDelete;
        }
        [self setTrashDropTargetActive:NO isInternalDrag:NO commandHeld:NO];
        [self setExternalDragHighlightTileInternal:dropTarget];
        [self relayoutImmediate];
        return (dropTarget.kind == DKTileKindFolder) ? NSDragOperationMove : NSDragOperationCopy;
    }

    // Pin mode: open live insertion gap in Apps section (for .app) or Others section (for files/folders)
    [self setTrashDropTargetActive:NO isInternalDrag:NO commandHeld:NO];
    [self setExternalDragHighlightTileInternal:nil];
    NSUInteger gapIdx = [self externalPinIndexForLocalPoint:localPt inAppsSection:allApps];
    [self setExternalDragGapOpen:YES atIndex:gapIdx];
    [self relayoutImmediate];
    return NSDragOperationCopy;
}

- (void)dockViewDraggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    [self cancelSpringLoading];
    self.springCompletedTile = nil;
    [self clearExternalDragVisualState];
    [self setTrashShowingEjectState:NO];
    [self dockViewMouseExited];
}

- (BOOL)dockViewPerformDragOperation:(id<NSDraggingInfo>)sender {
    [self cancelSpringLoading];
    self.springCompletedTile = nil;
    NSPoint localPt = sender.draggingLocation;
    NSUInteger plannedGapIdx = self.externalDragGapActive ? self.externalDragGapIndex : NSNotFound;

    NSArray<NSURL *> *urls = [self fileURLsFromDraggingInfo:sender];
    NSString *webTitle = nil;
    NSURL *webURL = (urls.count == 0) ? [self webURLFromDraggingInfo:sender outTitle:&webTitle] : nil;

    [self clearExternalDragVisualState];
    [self setTrashShowingEjectState:NO];

    if (webURL) {
        NSUInteger insertIdx = (plannedGapIdx != NSNotFound)
            ? plannedGapIdx
            : [self externalPinIndexForLocalPoint:localPt inAppsSection:NO];
        DKTile *added = [self.model addWebURL:webURL title:webTitle atOverallIndex:insertIdx];
        [self dockViewMouseExited];
        return added != nil;
    }

    if (urls.count == 0) {
        return NO;
    }

    BOOL allVolumes = YES;
    BOOL allApps = YES;
    for (NSURL *u in urls) {
        if (![DKActions isRemovableVolumeURL:u]) allVolumes = NO;
        if (![u.pathExtension.lowercaseString isEqualToString:@"app"]) allApps = NO;
    }

    DKTile *dropTarget = [self dropTargetTileForFileURLs:urls
                                            atLocalPoint:localPt
                                           allAppBundles:allApps
                                              allVolumes:allVolumes];
    if (dropTarget) {
        // Exact macOS 14-27 Dock.app DOCKTrashTile dragDrop: moves dropped files/apps straight to Trash
        // with native crumple sound & Finder Undo (no blocking confirmation alert!).
        BOOL handled = [self.actions handleFileDrop:urls ontoTile:dropTarget confirmTrash:NO];
        [self dockViewMouseExited];
        return handled;
    }

    // Pin dropped URLs into Dock at exact gap slot
    NSUInteger insertIdx = (plannedGapIdx != NSNotFound)
        ? plannedGapIdx
        : [self externalPinIndexForLocalPoint:localPt inAppsSection:allApps];
    BOOL anyAdded = NO;
    for (NSURL *u in urls) {
        if ([self.model addFileURL:u atOverallIndex:insertIdx]) {
            anyAdded = YES;
            insertIdx++;
        }
    }
    [self dockViewMouseExited];
    return anyAdded;
}


#pragma mark - DKDockHostViewDelegate (Accessibility & Keyboard Forwarding)

- (NSArray *)dockViewAccessibilityChildren {
    NSMutableArray *children = [NSMutableArray array];
    NSMutableSet<NSString *> *aliveKeys = [NSMutableSet set];
    for (DKTile *t in self.model.allTiles) {
        if (t.layer.hidden) continue;
        DKTileAccessibilityElement *el = [self accessibilityElementForTile:t];
        [children addObject:el];
        NSString *key = t.identifier.length > 0 ? t.identifier : [NSString stringWithFormat:@"%p", t];
        [aliveKeys addObject:key];
    }
    for (NSString *k in [self.axElementCache.allKeys copy]) {
        if (![aliveKeys containsObject:k]) {
            [self.axElementCache removeObjectForKey:k];
        }
    }
    return children;
}

- (nullable id)dockViewAccessibilityFocusedElement {
    if (!self.keyboardFocusActive || !self.focusedTile) return nil;
    return [self accessibilityElementForTile:self.focusedTile];
}

- (BOOL)dockViewHandleKeyDown:(NSEvent *)event {
    return [self handleKeyboardEvent:event];
}

@end
