/* no-langinfo-macros.h — force-included (-include) into C++ builds.
 *
 * From wasi-sdk 35, libc++'s <locale> (and so <iostream>, <sstream>, ...)
 * includes <langinfo.h>, whose nl_item names are macros in wasi-libc, as
 * in musl: ERA is `#define ERA 0x2002C`, which breaks any C++ enum with
 * a value named ERA (DuckDB's DatePartSpecifier::ERA). Including it
 * first and removing the macro keeps a later include, which its guard
 * skips, from bringing it back. Code that calls nl_langinfo(ERA) would
 * need the value; none of ours does.
 */
#include <langinfo.h>
#undef ERA
