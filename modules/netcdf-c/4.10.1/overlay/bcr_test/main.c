#include <netcdf.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(call)                                                       \
    do {                                                                  \
        int status_ = (call);                                             \
        if (status_ != NC_NOERR) {                                        \
            fprintf(stderr, "%s:%d: %s: %s\n", __FILE__, __LINE__, #call, \
                    nc_strerror(status_));                                \
            return 1;                                                     \
        }                                                                 \
    } while (0)

/* Writes a deflated netCDF-4 variable with an attribute, then reads both back. */
int main(void) {
    const char *dir = getenv("TEST_TMPDIR");
    char path[4096];
    int ncid, dimid, varid, format, shuffle, deflate, level;
    int written[6] = {1, -2, 3, -4, 5, -6};
    int read[6] = {0};
    char units[6] = {0};

    snprintf(path, sizeof path, "%s/consumer.nc", dir ? dir : ".");

    CHECK(nc_create(path, NC_NETCDF4 | NC_CLOBBER, &ncid));
    CHECK(nc_def_dim(ncid, "x", 6, &dimid));
    CHECK(nc_def_var(ncid, "v", NC_INT, 1, &dimid, &varid));
    CHECK(nc_def_var_deflate(ncid, varid, 1, 1, 4));
    CHECK(nc_put_att_text(ncid, varid, "units", 5, "metre"));
    CHECK(nc_put_var_int(ncid, varid, written));
    CHECK(nc_close(ncid));

    CHECK(nc_open(path, NC_NOWRITE, &ncid));
    CHECK(nc_inq_format(ncid, &format));
    CHECK(nc_inq_varid(ncid, "v", &varid));
    CHECK(nc_inq_var_deflate(ncid, varid, &shuffle, &deflate, &level));
    CHECK(nc_get_var_int(ncid, varid, read));
    CHECK(nc_get_att_text(ncid, varid, "units", units));
    CHECK(nc_close(ncid));

    if (format != NC_FORMAT_NETCDF4) {
        fprintf(stderr, "format %d, expected netCDF-4\n", format);
        return 1;
    }
    if (!shuffle || !deflate || level != 4) {
        fprintf(stderr, "shuffle %d, deflate %d, level %d; expected 1, 1, 4\n", shuffle, deflate,
                level);
        return 1;
    }
    if (memcmp(written, read, sizeof written) != 0) {
        fprintf(stderr, "values read back differ from those written\n");
        return 1;
    }
    if (strcmp(units, "metre") != 0) {
        fprintf(stderr, "units \"%s\", expected \"metre\"\n", units);
        return 1;
    }
    printf("%s\n", nc_inq_libvers());
    return 0;
}
