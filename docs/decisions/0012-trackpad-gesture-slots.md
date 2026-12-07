# 0012. Trackpad gesture slots

Status: Accepted

## Context

The Trackpad tool shipped in 1.3.4 with two taps behind one switch: three fingers (middle click once turned on) and
four fingers. The gesture arbiter now also tells apart two-finger rotation, two- or three-finger pinch and
four-finger horizontal swipes. Each of those motions is already used by someone: the system (rotate, zoom, swipe
between Spaces, three-finger drag), apps that handle them natively, or MacPocket's own Window Switcher. A person who
turned the tool on in 1.3.4 for a middle click must not find their tabs closing on a pinch after updating.

## Decision

- **A gesture is on when its slot holds an action.** Settings keep one map from slot to binding (the 1.3.4 key and
  format, so a 1.3.4 blob loads as is). New slots start absent and absent means off, so neither the update nor the
  main switch starts a gesture nobody chose. On the page each gesture has its own switch; turning it on stores a
  suggested action (rotate → next/previous tab, pinch → close/reopen tab, swipes → sidebars) and shows the picker,
  turning it off removes the slot again.
- **Profiles and excluded apps work as for mouse buttons**: a missing key inherits the global binding, an explicit
  "Değiştirme" opts out, an excluded app gets nothing. The frontmost app is read on the main actor when a gesture
  fires.
- **Only assigned gestures are recognized.** The arbiter configuration is derived from the slots that hold an
  executable action globally or in any profile; with none the contact stream is not subscribed.
- **Direction.** Slots are named by physical direction. Content follows the fingers, as with natural scrolling and
  the system's Spaces swipe, so a swipe to the right suggests the left sidebar. "Yönü ters çevir" maps a physical
  swipe to the other slot, in every profile at once.
- **Half taps replace, they do not fall back.** Four-finger swipes collide with the system's Spaces swipe, so the
  side gestures can be four-finger taps on the left or right half instead. In that mode the whole-trackpad
  four-finger tap and the swipes are inert; an unassigned half does nothing rather than running the four-finger tap,
  so one tap never means two things and a profile's opt-out stays an opt-out.
- **Rotation sensitivity is three named steps** (45°, 30°, 20° per step), not a free slider.
- **Aspect.** The arbiter keeps its default trackpad aspect (1.6): the driver reports no surface size without
  another private call per device, and the aspect only shifts where rotation and pinch are told apart.
- **Conflicts are warnings.** System preferences are read from both trackpad domains (Look Up tap, `TrackpadPinch`,
  `TrackpadRotate`, three-finger swipes and drag against a three-finger pinch, `TrackpadFourFingerHorizSwipeGesture`
  = 2 against swipes) together with the Window Switcher's four-finger horizontal swipe. A key missing from every
  domain counts as off. Suppressing the system gesture is left to a later change.

## Consequences

- Updating never changes what a trackpad does; every new gesture is one switch away.
- Turning a gesture off forgets its action; turning it on again starts from the suggestion.
- Settings grew from a few hundred bytes to possibly hundreds of kilobytes with many profiles; the load limit is
  1 MiB, as for mouse buttons.
