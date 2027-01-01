#!/bin/bash
# user_run.sh: make a registry module's own xz code run, against the xz 5.8.5 that the row has just
# built it with, in the draft root $W/draft. A build alone doesn't: most of these modules' tests never
# reach liblzma, and the ones that are libraries don't even link it. One round trip per module, with
# its xz or LZMA path named, so that nothing else can answer for it. Exit 2 when the check itself is at
# fault. Reads W, BZL, USER_MODULE and USER_FLAGS.
set -euo pipefail
cd "$W/draft"
read -r -a F <<< "$USER_FLAGS"
T="$W/user-run"; mkdir -p "$T"
say() { echo "$1"; echo "- $1" >> "$GITHUB_STEP_SUMMARY"; }
file_of() { $BZL cquery ${F[@]+"${F[@]}"} --output=files "$1" 2>/dev/null | sed -n 1p; }
# a cc_test in //run, from the source on standard input, with the deps given
cc() {
  mkdir -p run
  cat > run/run_test.cc
  {
    echo 'load("@rules_cc//cc:cc_test.bzl", "cc_test")'
    echo
    echo 'cc_test('
    echo '    name = "run_test",'
    echo '    size = "small",'
    echo '    srcs = ["run_test.cc"],'
    echo '    deps = ['
    printf '        "%s",\n' "$@"
    echo '    ],'
    echo ')'
  } > run/BUILD.bazel
  # xz's own floor, so it lifts nothing.
  grep -q '"rules_cc"' MODULE.bazel || echo 'bazel_dep(name = "rules_cc", version = "0.2.9")' >> MODULE.bazel
  rc=0
  $BZL test ${F[@]+"${F[@]}"} --nocache_test_results --test_output=errors //run:run_test 2>&1 | tee "$W/user-run.txt" || rc=$?
  [ "$rc" = 0 ] && grep -qE '^//run:run_test +PASSED' "$W/user-run.txt" \
    || { say "$USER_MODULE's xz code, run: FAILED (exit $rc)"; echo "::error::$USER_MODULE's own xz code fails with 5.8.5"; exit 1; }
}
case "$USER_MODULE" in
  grub)
    # Its xz path needs a cross-built decompressor image, so this only shows that the program holds
    # liblzma: without lzma_code its configure check turns xz off and the build still passes.
    M="$(file_of @grub//:grub-mkimage)"
    [ -e "$M" ] || { echo "::error::probe: no grub-mkimage"; exit 2; }
    nm "$M" > "$W/user-run.txt"
    grep ' T lzma_code$' "$W/user-run.txt" > /dev/null || { echo "::error::grub-mkimage was built without xz"; exit 1; }
    say "grub-mkimage holds 5.8.5's lzma_code: linked, not run"; exit 0
    ;;
  kmod)
    M="$(file_of @kmod//:modinfo)"; K="$(file_of @kmod//tests:fake_ko)"
    { [ -e "$M" ] && [ -e "$K" ]; } || { echo "::error::probe: no modinfo or fake.ko"; exit 2; }
    cp -L "$K" "$T/fake.ko"; xz -f --check=crc32 "$T/fake.ko"
    "$M" "$T/fake.ko.xz" | tee "$W/user-run.txt"
    grep 'license: *GPL' "$W/user-run.txt" > /dev/null || { echo "::error::modinfo does not read a .ko.xz"; exit 1; }
    ;;
  squashfs-tools)
    M="$(file_of @squashfs-tools//:mksquashfs)"; U="$(file_of @squashfs-tools//:unsquashfs)"
    { [ -e "$M" ] && [ -e "$U" ]; } || { echo "::error::probe: no mksquashfs or unsquashfs"; exit 2; }
    mkdir -p "$T/in"; seq 1 60000 > "$T/in/f"
    "$M" "$T/in" "$T/out.sqfs" -comp xz -noappend -no-progress > "$W/user-run.txt"
    "$U" -s "$T/out.sqfs" | grep '^Compression xz' || { echo "::error::the image is not compressed with xz"; exit 1; }
    "$U" -no-progress -no-xattrs -d "$T/out" "$T/out.sqfs" >> "$W/user-run.txt"
    cmp "$T/in/f" "$T/out/f"
    ;;
  boost.iostreams)
    cc @boost.iostreams//:boost.iostreams <<'C'
#include <iterator>
#include <sstream>
#include <string>
#include <boost/iostreams/copy.hpp>
#include <boost/iostreams/filter/lzma.hpp>
#include <boost/iostreams/filtering_streambuf.hpp>
namespace io = boost::iostreams;
int main() {
  std::string in;
  for (int i = 0; i < 20000; ++i) in += std::to_string(i);
  std::stringstream plain(in), packed, out;
  {
    io::filtering_streambuf<io::input> f;
    f.push(io::lzma_compressor());
    f.push(plain);
    io::copy(f, packed);
  }
  if (packed.str().compare(0, 5, "\xFD" "7zXZ") != 0) return 1;
  io::filtering_streambuf<io::input> f;
  f.push(io::lzma_decompressor());
  f.push(packed);
  io::copy(f, out);
  return out.str() == in ? 0 : 2;
}
C
    ;;
  riegeli)
    cc @riegeli//riegeli/xz:xz_reader @riegeli//riegeli/xz:xz_writer @riegeli//riegeli/bytes:read_all \
      @riegeli//riegeli/bytes:string_reader @riegeli//riegeli/bytes:string_writer <<'C'
#include <string>
#include "riegeli/bytes/read_all.h"
#include "riegeli/bytes/string_reader.h"
#include "riegeli/bytes/string_writer.h"
#include "riegeli/xz/xz_reader.h"
#include "riegeli/xz/xz_writer.h"
int main() {
  std::string in, packed, out;
  for (int i = 0; i < 20000; ++i) in += std::to_string(i);
  riegeli::StringWriter<> sw(&packed);
  riegeli::XzWriter<> w(&sw);
  if (!w.Write(in) || !w.Close() || !sw.Close()) return 1;
  if (packed.compare(0, 5, "\xFD" "7zXZ") != 0) return 2;
  riegeli::StringReader<> sr(packed);
  riegeli::XzReader<> r(&sr);
  if (!riegeli::ReadAll(r, out).ok()) return 3;
  return out == in ? 0 : 4;
}
C
    ;;
  folly)
    cc @folly//folly/compression:compression <<'C'
#include <string>
#include <folly/compression/Compression.h>
int main() {
  std::string in;
  for (int i = 0; i < 20000; ++i) in += std::to_string(i);
  auto codec = folly::compression::getCodec(folly::compression::CodecType::LZMA2);
  const std::string packed = codec->compress(in);
  if (packed.size() >= in.size()) return 1;
  return codec->uncompress(packed, in.size()) == in ? 0 : 2;
}
C
    ;;
  *) echo "::error::probe: user_run.sh has no check for $USER_MODULE"; exit 2 ;;
esac
say "$USER_MODULE's own xz code, run against 5.8.5: passed"
