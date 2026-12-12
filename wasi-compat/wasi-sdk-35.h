/* wasi-sdk-35.h — force-included (-include) into DuckDB's build, for
 * what changed under it in wasi-sdk 35 (LLVM 23's libc++).
 *
 * <langinfo.h>: libc++'s <locale> (and so <iostream>, <sstream>, ...)
 * now includes it, and its nl_item names are macros in wasi-libc, as in
 * musl: ERA is `#define ERA 0x2002C`, which breaks any C++ enum with a
 * value named ERA (DuckDB's DatePartSpecifier::ERA, ICU's calendars).
 * Including it first and removing the macro keeps a later include,
 * which its guard skips, from bringing it back. Code that calls
 * nl_langinfo(ERA) would need the value; none of ours does.
 *
 * <exception>, <stdio.h>: libc++ no longer includes them from the
 * headers that code relied on: DuckDB's http_util.cpp uses
 * std::exception_ptr, and nanobind's headers fprintf to stderr, without
 * including them.
 */
#include <langinfo.h>
#undef ERA
#include <stdio.h>

#ifdef __cplusplus
#include <exception>
#endif
