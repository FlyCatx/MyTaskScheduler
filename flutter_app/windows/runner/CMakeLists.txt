cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Window title / version strings are UTF-8 Chinese; compile the runner as UTF-8 so
# they are not reinterpreted with the system ANSI code page.
target_compile_options(${BINARY_NAME} PRIVATE /utf-8)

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
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
# SetWindowSubclass / DefSubclassProc (Flutter view hit-test handoff).
target_link_libraries(${BINARY_NAME} PRIVATE "comctl32.lib")
# CreatePolygonRgn / SetWindowRgn (rounded window outline, window_region.h).
target_link_libraries(${BINARY_NAME} PRIVATE "gdi32.lib")
# WTSRegisterSessionNotification / WTSUnRegisterSessionNotification
# (WM_WTSSESSION_CHANGE lock/unlock monitoring).
target_link_libraries(${BINARY_NAME} PRIVATE "wtsapi32.lib")
# SetCurrentProcessExplicitAppUserModelID / protocol-activation forwarding
# (0.5.0 actionable Windows notifications, see main.cpp).
target_link_libraries(${BINARY_NAME} PRIVATE "shell32.lib")
# RegisterSuspendResumeNotification / UnregisterSuspendResumeNotification
# (WM_POWERBROADCAST suspend/resume). user32 is part of the default Windows
# libraries; spelling it out keeps the power-event dependency visible here.
target_link_libraries(${BINARY_NAME} PRIVATE "user32.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
