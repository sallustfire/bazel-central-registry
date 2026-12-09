/* What this build of libcurl reports for the settings that the module's flags choose:
 * the TLS library (ssl_lib), HTTP/2 (http2), and the default CA bundle and CA path
 * (ca_bundle, ca_path). Shared by flag_scope_tool and flag_scope_test. */
#ifndef FLAG_SCOPE_REPORT_H
#define FLAG_SCOPE_REPORT_H

#include <stdio.h>
#include <curl/curl.h>

static int flag_scope_report(char *buf, size_t len) {
    const curl_version_info_data *info = curl_version_info(CURLVERSION_NOW);
    char *cainfo = NULL;
    char *capath = NULL;
    CURL *curl = curl_easy_init();
    if(!curl) {
        return 1;
    }
    curl_easy_getinfo(curl, CURLINFO_CAINFO, &cainfo);
    curl_easy_getinfo(curl, CURLINFO_CAPATH, &capath);
    snprintf(buf, len, "ssl=%s http2=%s cainfo=%s capath=%s",
             info->ssl_version ? info->ssl_version : "none",
             (info->features & CURL_VERSION_HTTP2) ? "yes" : "no",
             cainfo ? cainfo : "none",
             capath ? capath : "none");
    curl_easy_cleanup(curl);
    return 0;
}

#endif
