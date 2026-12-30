import { UI_MOTION_STANDARD } from '../utils/UiTokens';

export function animateCampusFilter(change: () => void): void {
  animateTo({ duration: UI_MOTION_STANDARD, curve: Curve.EaseInOut }, change);
}

export function campusFilterTransition(): TransitionEffect {
  return TransitionEffect.OPACITY
    .combine(TransitionEffect.translate({ y: -10 }))
    .combine(TransitionEffect.scale({ x: 0.98, y: 0.98 }));
}
