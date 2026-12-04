import SurfacesApp
import WorkApp

/// Slices don't import each other, so Work's card provider meets Surfaces' protocol here. `EdgeDeckCoordinator` casts `edgeShelfWork` to it.
extension ShelfWork: @retroactive EdgeCardProviding {}
