# Derived from upstream's src/makelist, under the terms in COPYING.

BEGIN {
    print "/* Automatically generated file, do not edit */"
    if (flag == "-h") {
        hdr = ARGV[1]
        sub(/.*\//, "", hdr)
        gsub(/\./, "_", hdr)
        printf "#ifndef _h_%s\n#define _h_%s\n", hdr, hdr
    } else if (flag == "-bh")
        print "static const struct el_bindings_t el_func_help[] = {"
}

(flag == "-h" || flag == "-bh") && /\(\):/ && $2 ~ /^(vi|em|ed)/ {
    name = substr($2, 1, length($2) - 3)
    if (flag == "-h")
        printf "libedit_private el_action_t\t%s (EditLine *, wint_t);\n", name
    else {
        fname = name
        gsub(/_/, "-", fname)
        printf "    { %-30.30s %-30.30s\n", toupper(name) ",", "L\"" fname "\","
        described = 1
    }
}

flag == "-bh" && described && /^ \*/ {
    $1 = ""
    printf "      L\"%s\" },\n", substr($0, 2)
    described = 0
}

(flag == "-fh" || flag == "-fc") && /el_action_t/ { functions[++count] = $3 }

END {
    if (flag == "-h")
        printf "#endif /* _h_%s */\n", hdr
    else if (flag == "-bh")
        print "};"
    else {
        asort(functions)
        if (flag == "-fh") {
            for (i = 1; i <= count; i++)
                printf "#define\t%-30.30s\t%3d\n", toupper(functions[i]), i - 1
            printf "#define\t%-30.30s\t%3d\n", "EL_NUM_FCNS", count
        } else {
            printf "static const el_func_t el_func[] = {"
            for (i = 1; i <= count; i++)
                printf "%s%-26.26s ", i % 2 ? "\n    " : "", functions[i] ","
            print "\n};"
        }
    }
}
