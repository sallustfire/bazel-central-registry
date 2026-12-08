/* <unistd.h>, which MSVC's library lacks: the names upstream takes from it, from the headers where
 * MSVC declares them. */
#ifndef HTSLIB_MSVC_UNISTD_H
#define HTSLIB_MSVC_UNISTD_H

#include <direct.h>
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <io.h>
#include <process.h>
#include <share.h>
#include <stdint.h>
#include <stdlib.h>

#ifndef _SSIZE_T_DEFINED
#define _SSIZE_T_DEFINED
typedef intptr_t ssize_t;
#endif

#define F_OK 0
#define W_OK 2
#define R_OK 4
/* MSVC's access() takes no execute bit, and rejects any mode it doesn't know. */
#define X_OK 0

#define STDIN_FILENO 0
#define STDOUT_FILENO 1
#define STDERR_FILENO 2

/* After <direct.h>, which declares the one-argument mkdir. */
#define mkdir(path, mode) _mkdir(path)

static __inline int truncate(const char *path, __int64 length) {
    int fd, err;
    if (_sopen_s(&fd, path, _O_WRONLY | _O_BINARY, _SH_DENYNO, 0) != 0) return -1;
    err = _chsize_s(fd, length);
    _close(fd);
    if (err != 0) {
        errno = err;
        return -1;
    }
    return 0;
}

#endif
