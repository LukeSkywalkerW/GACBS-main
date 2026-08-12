#pragma once

// The original Linux-oriented GACBS source relies on the non-standard `uint`
// typedef supplied transitively by GNU system headers.  MSVC/CUDA on Windows
// does not provide it, so inject the same unsigned-int alias at compile time
// without modifying the upstream algorithm source tree.
using uint = unsigned int;
