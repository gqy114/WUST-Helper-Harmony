export function animateCampusFilter(change: () => void): void {
  animateTo({ duration: 180, curve: Curve.EaseInOut }, change);
}

export function campusFilterTransition(): TransitionEffect {
  return TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -8 }));
}
