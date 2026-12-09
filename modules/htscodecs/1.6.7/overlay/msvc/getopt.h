/* <getopt.h>, which MSVC's library lacks: getopt and getopt_long as GNU's work, which upstream's
 * programs and tests rely on. Operands move behind the options, so an option may follow them
 * ("bgzip in.txt -o out.gz"), unless optstring starts with '+'; after a leading '-', each operand
 * comes back as the argument of option 1. A ':' next returns ':' for a missing argument, quietly.
 * The state is static: each file that calls getopt has its own, as a program's main() needs. */
#ifndef HTSLIB_MSVC_GETOPT_H
#define HTSLIB_MSVC_GETOPT_H

#include <stdio.h>
#include <string.h>

struct option {
    const char *name;
    int has_arg;
    int *flag;
    int val;
};

#define no_argument 0
#define required_argument 1
#define optional_argument 2

static char *optarg;
static int optind = 1, opterr = 1, optopt;

/* The option characters left in the current argument, and the operands passed over so far, which
 * lie between first_operand and last_operand. */
static char *hts_getopt_next;
static int hts_getopt_first_operand = 1, hts_getopt_last_operand = 1;

static __inline int hts_getopt_is_operand(const char *arg) {
    return arg[0] != '-' || arg[1] == '\0';
}

/* Moves the operands passed over behind the options found after them. */
static __inline void hts_getopt_exchange(char **argv) {
    int bottom = hts_getopt_first_operand, middle = hts_getopt_last_operand, top = optind;
    while (top > middle && middle > bottom) {
        int i, len;
        char *swap;
        if (top - middle > middle - bottom) {
            len = middle - bottom;
            for (i = 0; i < len; i++) {
                swap = argv[bottom + i];
                argv[bottom + i] = argv[top - len + i];
                argv[top - len + i] = swap;
            }
            top -= len;
        } else {
            len = top - middle;
            for (i = 0; i < len; i++) {
                swap = argv[bottom + i];
                argv[bottom + i] = argv[middle + i];
                argv[middle + i] = swap;
            }
            bottom += len;
        }
    }
    hts_getopt_first_operand += optind - hts_getopt_last_operand;
    hts_getopt_last_operand = optind;
}

static __inline int hts_getopt_long_option(int argc, char *const argv[], const struct option *longopts,
                                           int *longindex, int quiet) {
    const char *name = hts_getopt_next, *arg = argv[optind];
    size_t len = strcspn(name, "=");
    const struct option *found = NULL;
    int ambiguous = 0, i;

    for (i = 0; longopts[i].name != NULL; i++) {
        if (strncmp(longopts[i].name, name, len) != 0) continue;
        if (strlen(longopts[i].name) == len) {
            found = &longopts[i];
            ambiguous = 0;
            break;
        }
        if (found == NULL)
            found = &longopts[i];
        else if (found->has_arg != longopts[i].has_arg || found->flag != longopts[i].flag ||
                 found->val != longopts[i].val)
            ambiguous = 1;
    }
    hts_getopt_next = NULL;
    optind++;
    if (found == NULL || ambiguous) {
        if (opterr && !quiet) {
            if (ambiguous)
                fprintf(stderr, "%s: option '%s' is ambiguous\n", argv[0], arg);
            else
                fprintf(stderr, "%s: unrecognized option '%s'\n", argv[0], arg);
        }
        optopt = 0;
        return '?';
    }
    if (name[len] == '=') {
        if (found->has_arg == no_argument) {
            if (opterr && !quiet) fprintf(stderr, "%s: option '--%s' doesn't allow an argument\n", argv[0], found->name);
            optopt = found->val;
            return '?';
        }
        optarg = (char *)name + len + 1;
    } else if (found->has_arg == required_argument) {
        if (optind >= argc) {
            if (opterr && !quiet) fprintf(stderr, "%s: option '--%s' requires an argument\n", argv[0], found->name);
            optopt = found->val;
            return quiet ? ':' : '?';
        }
        optarg = argv[optind++];
    }
    if (longindex != NULL) *longindex = (int)(found - longopts);
    if (found->flag != NULL) {
        *found->flag = found->val;
        return 0;
    }
    return found->val;
}

static __inline int getopt_long(int argc, char *const argv[], const char *optstring, const struct option *longopts,
                                int *longindex) {
    char **args = (char **)argv;
    int permute = 1, in_order = 0, quiet;
    const char *spec;
    char c;

    if (optstring[0] == '+')
        permute = 0, optstring++;
    else if (optstring[0] == '-')
        permute = 0, in_order = 1, optstring++;
    quiet = optstring[0] == ':';
    optarg = NULL;
    if (optind == 0) optind = 1;
    if (optind == 1 && hts_getopt_next == NULL) hts_getopt_first_operand = hts_getopt_last_operand = 1;

    if (hts_getopt_next == NULL || *hts_getopt_next == '\0') {
        hts_getopt_next = NULL;
        if (hts_getopt_last_operand > optind) hts_getopt_last_operand = optind;
        if (hts_getopt_first_operand > optind) hts_getopt_first_operand = optind;
        if (permute) {
            if (hts_getopt_first_operand != hts_getopt_last_operand && hts_getopt_last_operand != optind)
                hts_getopt_exchange(args);
            else if (hts_getopt_last_operand != optind)
                hts_getopt_first_operand = optind;
            while (optind < argc && hts_getopt_is_operand(argv[optind])) optind++;
            hts_getopt_last_operand = optind;
        }
        if (optind < argc && strcmp(argv[optind], "--") == 0) {
            optind++;
            if (hts_getopt_first_operand != hts_getopt_last_operand && hts_getopt_last_operand != optind)
                hts_getopt_exchange(args);
            else if (hts_getopt_first_operand == hts_getopt_last_operand)
                hts_getopt_first_operand = optind;
            hts_getopt_last_operand = argc;
            optind = argc;
        }
        if (optind >= argc) {
            if (hts_getopt_first_operand != hts_getopt_last_operand) optind = hts_getopt_first_operand;
            return -1;
        }
        if (hts_getopt_is_operand(argv[optind])) {
            if (!in_order) return -1;
            optarg = argv[optind++];
            return 1;
        }
        if (longopts != NULL && argv[optind][1] == '-') {
            hts_getopt_next = argv[optind] + 2;
            return hts_getopt_long_option(argc, argv, longopts, longindex, quiet);
        }
        hts_getopt_next = argv[optind] + 1;
    }

    c = *hts_getopt_next++;
    spec = c == ':' ? NULL : strchr(optstring, c);
    if (*hts_getopt_next == '\0') optind++;
    if (spec == NULL) {
        if (opterr && !quiet) fprintf(stderr, "%s: invalid option -- '%c'\n", argv[0], c);
        optopt = c;
        return '?';
    }
    if (spec[1] == ':') {
        if (*hts_getopt_next != '\0') {
            optarg = hts_getopt_next;
            optind++;
        } else if (spec[2] != ':') {
            if (optind >= argc) {
                if (opterr && !quiet) fprintf(stderr, "%s: option requires an argument -- '%c'\n", argv[0], c);
                optopt = c;
                c = quiet ? ':' : '?';
            } else {
                optarg = argv[optind++];
            }
        }
        hts_getopt_next = NULL;
    }
    return c;
}

static __inline int getopt(int argc, char *const argv[], const char *optstring) {
    return getopt_long(argc, argv, optstring, NULL, NULL);
}

#endif
