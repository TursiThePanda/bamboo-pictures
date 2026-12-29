cmake_minimum_required(VERSION 3.21)
project(BambooPictures VERSION 0.2.0 LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

find_package(Qt6 6.9 REQUIRED COMPONENTS Quick QuickControls2 Network Sql Concurrent Test ShaderTools Svg)
find_package(exiv2 REQUIRED CONFIG)
find_package(PkgConfig REQUIRED)
pkg_check_modules(heif REQUIRED IMPORTED_TARGET libheif)
qt_standard_project_setup(REQUIRES 6.9)

add_library(core STATIC
  src/Picture.h src/Cards.h
  src/Copies.h src/Copies.cpp
  src/Filter.h src/Filter.cpp
  src/Words.h src/Words.cpp
  src/Grouping.h src/Grouping.cpp
  src/TileLayout.h src/TileLayout.cpp
  src/Decoder.h src/Decoder.cpp
  src/Metadata.h src/Metadata.cpp
  src/Store.h src/Store.cpp
  src/Thumbnails.h src/Thumbnails.cpp)
target_include_directories(core PUBLIC src)
target_link_libraries(core PUBLIC Qt6::Quick Qt6::Sql Qt6::Concurrent Exiv2::exiv2lib PkgConfig::heif)
if(WIN32)
  target_sources(core PRIVATE src/TreeWatch.h src/TreeWatch.cpp)
  target_link_libraries(core PRIVATE cfgmgr32)
endif()
target_compile_definitions(core PUBLIC BAMBOO_VERSION="${PROJECT_VERSION}")
if(NOT MSVC)
  target_compile_options(core PRIVATE -Wall -Wextra)
endif()

qt_add_executable(bamboo-pictures WIN32 MACOSX_BUNDLE src/main.cpp)
target_include_directories(bamboo-pictures PRIVATE src)
set(BAMBOO_APP_ID "cz.red-panda.bamboo-pictures" CACHE STRING "Name of the desktop file; a Flatpak allows no hyphen there")
target_compile_definitions(bamboo-pictures PRIVATE BAMBOO_APP_ID="${BAMBOO_APP_ID}")
set_source_files_properties(qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_qml_module(bamboo-pictures
  URI BambooPictures
  VERSION 1.0
  RESOURCE_PREFIX /qt/qml
  NO_PLUGIN
  SOURCES src/Library.h src/Library.cpp src/Updater.h src/Updater.cpp src/Glyphs.h src/Glyphs.cpp src/Help.h src/Help.cpp
  QML_FILES qml/Main.qml qml/Sidebar.qml qml/NavRow.qml qml/SectionHeader.qml qml/Gallery.qml qml/Tile.qml
            qml/Viewer.qml
            qml/WheelGlide.qml qml/TitleBar.qml qml/Glyph.qml qml/IconButton.qml qml/TextButton.qml qml/Picture.qml
            qml/Settings.qml qml/SelectionBar.qml qml/CopyBar.qml qml/AlbumMenu.qml qml/Theme.qml qml/ActionMenu.qml qml/MenuRow.qml qml/OrderMenu.qml qml/FilterPopup.qml qml/Toggle.qml
            qml/CardTile.qml qml/PlaceMenu.qml qml/Picker.qml qml/HelpWindow.qml)
qt_add_shaders(bamboo-pictures "shaders" PREFIX "/" FILES shaders/picture.frag)
file(GLOB texts RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS i18n/*.json docs/help/*.md docs/help/*/*.md)
qt_add_resources(bamboo-pictures "texts" PREFIX "/" FILES ${texts})
qt_add_resources(bamboo-pictures "assets" PREFIX "/" FILES assets/bamboo-pictures.png)
target_link_libraries(bamboo-pictures PRIVATE core Qt6::QuickControls2 Qt6::Network Qt6::Svg)
if(UNIX AND NOT APPLE)
  find_package(Qt6 REQUIRED COMPONENTS DBus Widgets)
  target_link_libraries(bamboo-pictures PRIVATE Qt6::Widgets)
  target_link_libraries(core PUBLIC Qt6::DBus)
endif()

enable_testing()
qt_add_executable(core-tests tests/core_tests.cpp src/Library.h src/Library.cpp src/Updater.h src/Updater.cpp)
qt_add_resources(core-tests "texts" PREFIX "/" FILES ${texts})
target_compile_definitions(core-tests PRIVATE SOURCES="${CMAKE_CURRENT_SOURCE_DIR}" PROGRAM="$<TARGET_FILE:bamboo-pictures>")
add_dependencies(core-tests bamboo-pictures) # which reads the pictures
target_link_libraries(core-tests PRIVATE core Qt6::Test Qt6::Network)
add_test(NAME core COMMAND core-tests)

# Windows and Linux have the bare bamboo frame, only macOS its rounded tile.
if(WIN32)
  enable_language(RC)
  target_sources(core-tests PRIVATE assets/manifest.rc)
  target_sources(bamboo-pictures PRIVATE assets/manifest.rc assets/bamboo-pictures.rc src/WinFrame.h src/WinFrame.cpp)
  target_link_libraries(bamboo-pictures PRIVATE dwmapi)
  # Updates of an installed copy. The feed is a file of the newest release, signed with the key whose public half is in packaging/.
  # Tests build with a feed and a key of their own.
  file(STRINGS packaging/update-key.txt key LIMIT_COUNT 1)
  set(BAMBOO_FEED "https://github.com/TursiThePanda/bamboo-pictures/releases/latest/download/appcast-windows.xml" CACHE STRING "Feed of updates")
  set(BAMBOO_ED_KEY "${key}" CACHE STRING "Public key of updates")
  find_library(WINSPARKLE NAMES WinSparkle winsparkle REQUIRED)
  find_path(WINSPARKLE_INCLUDE winsparkle.h PATH_SUFFIXES winsparkle REQUIRED)
  target_include_directories(bamboo-pictures PRIVATE ${WINSPARKLE_INCLUDE})
  target_link_libraries(bamboo-pictures PRIVATE ${WINSPARKLE})
  target_compile_definitions(bamboo-pictures PRIVATE BAMBOO_WINSPARKLE BAMBOO_FEED="${BAMBOO_FEED}" BAMBOO_ED_KEY="${BAMBOO_ED_KEY}")
  set_source_files_properties(assets/bamboo-pictures.rc PROPERTIES OBJECT_DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/assets/bamboo-pictures.ico)
elseif(UNIX AND NOT APPLE)
  include(GNUInstallDirs)
  install(TARGETS bamboo-pictures RUNTIME)
  configure_file(packaging/app.desktop.in ${BAMBOO_APP_ID}.desktop @ONLY)
  configure_file(packaging/app.metainfo.xml.in ${BAMBOO_APP_ID}.metainfo.xml @ONLY)
  install(FILES ${CMAKE_CURRENT_BINARY_DIR}/${BAMBOO_APP_ID}.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
  install(FILES ${CMAKE_CURRENT_BINARY_DIR}/${BAMBOO_APP_ID}.metainfo.xml DESTINATION ${CMAKE_INSTALL_DATADIR}/metainfo)
  install(FILES assets/bamboo-pictures.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps RENAME ${BAMBOO_APP_ID}.svg)
endif()
