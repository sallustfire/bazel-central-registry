/* configure_file() semantics, from AC_DEFINE and AC_SUBST results. */
#define PROJECT_NAME "cmake mode"
#define PROJECT_VERSION_MAJOR 2
#define PROJECT_VERSION_MAJOR 1
/* #undef EMPTY */
#define EMPTY 0
/* #undef OFF_WORD */
/* #undef NO_WORD */
/* #undef ZERO_STRING */
/* #undef NOTFOUND_WORD */
#define NOTFOUND_LOWER
#define Y_WORD
#define BOOL_TRUE
/* #undef BOOL_FALSE */
#define BOOL_FALSE 0
/* #undef NOT_SET */
#define NOT_SET 0
#  define PROJECT_NAME keeps its indent
#define SUBST_ONLY substituted
#define QUOTED "say "hi" \ there"
#define QUOTED_BRACES "${QUOTED}"
#define VERSION_STRING "${PROJECT_NAME} ${PROJECT_VERSION_MAJOR}"
#define BOTH "from the define"
#define AT_IN_VALUE "@PROJECT_NAME@"
#define UNSET_AT ""
#define UNSET_BRACES "${NOT_SET}"
#define NESTED "${NAME_${PROJECT_VERSION_MAJOR}}"
#define GENERATOR_EXPRESSION "$<CONFIG>"
#define LONE_MARKS "a @ b $ c"
