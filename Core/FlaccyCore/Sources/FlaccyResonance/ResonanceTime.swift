import MidgarCore
import QuartzCore

/// The clock that the water goes by, and whatever changes places with it: the display's own, at the pace a recording asked
/// for (`MidgarFilmPace`). A film of it is then made of more pictures than it shows, and every one of them comes out whole.
public enum ResonanceTime {
    public static var now: CFTimeInterval { MidgarFilmPace.appTime(CACurrentMediaTime()) }
}
