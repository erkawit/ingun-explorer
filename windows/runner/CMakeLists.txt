cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "apps.cpp"
  "burn.cpp"
  "default.cpp"
  "dialog_switch.cpp"
  "eject.cpp"
  "flutter_window.cpp"
  "main.cpp"
  "native.cpp"
  "pick.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "write_image.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# CloudShare's Bluetooth and Wi-Fi. C++/WinRT reports trouble with exceptions,
# which the standard settings switch off, so this part is built on its own.
add_library(radio STATIC "radio.cpp")
# C++/WinRT needs C++20 for its coroutines.
target_compile_features(radio PRIVATE cxx_std_20)
target_compile_options(radio PRIVATE /W4 /wd4100 /EHsc /permissive- /bigobj)
target_compile_definitions(radio PRIVATE "NOMINMAX" "WIN32_LEAN_AND_MEAN")
target_link_libraries(radio PUBLIC windowsapp wlanapi)
target_link_libraries(${BINARY_NAME} PRIVATE radio)

# The PDF preview. C++/WinRT reports trouble with exceptions, which the standard
# settings switch off, and needs C++20 for its coroutines, so this part is
# built on its own.
add_library(pdf STATIC "pdf.cpp")
target_compile_features(pdf PRIVATE cxx_std_20)
target_compile_options(pdf PRIVATE /W4 /wd4100 /EHsc /permissive- /bigobj)
target_compile_definitions(pdf PRIVATE "NOMINMAX" "WIN32_LEAN_AND_MEAN" "UNICODE" "_UNICODE")
target_link_libraries(pdf PUBLIC windowsapp shcore)
target_link_libraries(${BINARY_NAME} PRIVATE pdf)

# The Windows share window. C++/WinRT needs exceptions, which the standard
# settings switch off, and C++20 for its coroutines, so it is built on its own.
add_library(share STATIC "share.cpp")
target_compile_features(share PRIVATE cxx_std_20)
target_compile_options(share PRIVATE /W4 /wd4100 /EHsc /permissive- /bigobj)
target_compile_definitions(share PRIVATE "NOMINMAX" "WIN32_LEAN_AND_MEAN")
target_link_libraries(share PUBLIC windowsapp)
target_link_libraries(${BINARY_NAME} PRIVATE share)

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE dwmapi ole32 advapi32 shell32 shlwapi comctl32 crypt32 windowscodecs uuid cfgmgr32 mpr)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
