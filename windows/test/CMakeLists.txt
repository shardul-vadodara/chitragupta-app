# The clipboard and the updater alone, without Flutter:
#   cmake -S windows/test -B build/native && cmake --build build/native --config Release
#   build/native/Release/clipboard_test.exe   (replaces what you have copied)
#   build/native/Release/update_test.exe
cmake_minimum_required(VERSION 3.14)
project(native_tests LANGUAGES CXX)
add_executable(clipboard_test clipboard_test.cpp ../runner/clipboard.cpp)
target_compile_features(clipboard_test PRIVATE cxx_std_17)
target_compile_definitions(clipboard_test PRIVATE UNICODE _UNICODE NOMINMAX)
if(MSVC)
  target_compile_options(clipboard_test PRIVATE /W4 /WX /wd4100)
endif()
add_executable(update_test update_test.cpp ../runner/update.cpp)
target_compile_features(update_test PRIVATE cxx_std_17)
target_compile_definitions(update_test PRIVATE UNICODE _UNICODE NOMINMAX)
if(MSVC)
  target_compile_options(update_test PRIVATE /W4 /WX /utf-8)
endif()
target_link_libraries(clipboard_test PRIVATE gdiplus ole32 shell32 user32 gdi32)
