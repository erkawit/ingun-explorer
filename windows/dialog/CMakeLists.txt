# The file dialog for other programs (dialog.cpp), once for 64-bit and once for
# 32-bit programs. ../CMakeLists.txt builds both.
cmake_minimum_required(VERSION 3.15)
project(ingun_dialog LANGUAGES CXX)

# The C++ runtime is built in: a program that loads this may have none.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
if(CMAKE_SIZEOF_VOID_P EQUAL 8)
  set(BITS 64)
else()
  set(BITS 32)
endif()

add_library(dialog SHARED "dialog.cpp" "dialog.def" "dialog.rc")
target_compile_features(dialog PRIVATE cxx_std_17)
target_compile_options(dialog PRIVATE /W4 /WX /EHsc /guard:cf)
target_compile_definitions(dialog PRIVATE UNICODE _UNICODE _WIN32_WINNT=0x0A00)
target_link_options(dialog PRIVATE /guard:cf)
target_link_libraries(dialog PRIVATE advapi32 ole32 shell32 shlwapi user32 uuid)
set_target_properties(dialog PROPERTIES OUTPUT_NAME "IngUnDialog${BITS}")
install(TARGETS dialog RUNTIME DESTINATION ".")
