# The clipboard alone, without Flutter:
#   cmake -S windows/test -B build/clipboard && cmake --build build/clipboard --config Release
#   build/clipboard/Release/clipboard_test.exe
# It replaces what you have copied.
cmake_minimum_required(VERSION 3.14)
project(clipboard_test LANGUAGES CXX)
add_executable(clipboard_test clipboard_test.cpp ../runner/clipboard.cpp)
target_compile_features(clipboard_test PRIVATE cxx_std_17)
target_compile_definitions(clipboard_test PRIVATE UNICODE _UNICODE NOMINMAX)
if(MSVC)
  target_compile_options(clipboard_test PRIVATE /W4 /WX /wd4100)
endif()
target_link_libraries(clipboard_test PRIVATE gdiplus ole32 shell32 user32 gdi32)
