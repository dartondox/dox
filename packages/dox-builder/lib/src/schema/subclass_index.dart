import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// Finds the classes that a class in another package extends or
/// implements.
///
/// The code of the app is read as text for this. The code of the packages
/// is not, so this looks at the libraries that the app uses. It is only
/// done when a class of a package is read, once for each build.
class SubclassIndex {
  SubclassIndex(this.roots);

  /// The libraries of the app to start from.
  final List<LibraryElement> roots;

  late final Set<InterfaceElement> _parents = _read();

  /// true when a class that the app can use has [element] above it
  bool hasSubclass(InterfaceElement element) {
    return _parents.contains(element);
  }

  Set<InterfaceElement> _read() {
    Set<InterfaceElement> parents = <InterfaceElement>{};
    Set<LibraryElement> seen = <LibraryElement>{...roots};
    List<LibraryElement> open = <LibraryElement>[...roots];
    while (open.isNotEmpty) {
      LibraryElement library = open.removeLast();
      for (InterfaceElement element in <InterfaceElement>[
        ...library.classes,
        ...library.enums,
        ...library.mixins,
      ]) {
        for (InterfaceType? parent in <InterfaceType?>[
          element.supertype,
          ...element.interfaces,
          ...element.mixins,
          if (element is MixinElement) ...element.superclassConstraints,
        ]) {
          if (parent != null) parents.add(parent.element);
        }
      }
      for (LibraryElement next in <LibraryElement>[
        ...library.exportedLibraries,
        for (LibraryFragment file in library.fragments)
          ...file.importedLibraries,
      ]) {
        if (!next.isInSdk && seen.add(next)) open.add(next);
      }
    }
    return parents;
  }
}
