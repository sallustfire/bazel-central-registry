// What a consumer of hdf5's four public libraries relies on: a file written through the C++ library, the high-level
// library's DDL parser and the high-level C++ packet table reads back, value for value, through the C library, the
// high-level C library and the C++ library, and the C++ library reports a failure by throwing. The C library has the
// deflate filter exactly when --@hdf5//:zlib is on, as it is by default.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include "H5Cpp.h"
#include "H5PacketTable.h"
#include "hdf5.h"
#include "hdf5_hl.h"

#define CHECK(cond)                                                         \
    do {                                                                    \
        if (!(cond)) {                                                      \
            std::fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #cond); \
            return 1;                                                       \
        }                                                                   \
    } while (0)

namespace {

constexpr int kRows = 3, kCols = 5, kInts = kRows * kCols, kPackets = 5;

// Distinct values, half of them negative, none reading the same in the other byte order.
int Value(int i) { return (i % 2 ? -1 : 1) * (0x01020304 + 0x01010101 * i); }

int Packet(int i) { return 1000 - 37 * i; }

}  // namespace

int Run() {
    CHECK((H5Zfilter_avail(H5Z_FILTER_DEFLATE) > 0) == (EXPECT_DEFLATE == 1));

    const char *tmp = std::getenv("TEST_TMPDIR");
    const std::string path = std::string(tmp ? tmp : ".") + "/consumer.h5";

    int ints[kInts];
    for (int i = 0; i < kInts; ++i) ints[i] = Value(i);
    int packets[kPackets];
    for (int i = 0; i < kPackets; ++i) packets[i] = Packet(i);

    {
        H5::H5File file(path, H5F_ACC_TRUNC);
        // Stored big-endian, so a little-endian machine converts on the way in and out.
        hsize_t dims[2] = {kRows, kCols};
        H5::DataSet ds = file.createDataSet("ints", H5::PredType::STD_I32BE, H5::DataSpace(2, dims));
        ds.write(ints, H5::PredType::NATIVE_INT);

        const hid_t fid = file.getId();
        // The DDL text goes through the high-level library's generated parser.
        const hid_t pair = H5LTtext_to_dtype("H5T_COMPOUND { H5T_STD_I32LE \"a\"; H5T_IEEE_F64LE \"b\"; }", H5LT_DDL);
        CHECK(pair >= 0);
        CHECK(H5Tcommit2(fid, "pair", pair, H5P_DEFAULT, H5P_DEFAULT, H5P_DEFAULT) >= 0);
        CHECK(H5Tclose(pair) >= 0);

        // One packet alone, then the rest at once.
        FL_PacketTable table(fid, "packets", H5T_NATIVE_INT, 2);
        CHECK(table.IsValid());
        CHECK(table.AppendPacket(&packets[0]) == 0);
        CHECK(table.AppendPackets(kPackets - 1, &packets[1]) == 0);
        CHECK(table.GetPacketCount() == kPackets);
    }

    // The C and high-level C libraries read back everything written.
    {
        const hid_t fid = H5Fopen(path.c_str(), H5F_ACC_RDONLY, H5P_DEFAULT);
        CHECK(fid >= 0);

        int rank = 0;
        CHECK(H5LTget_dataset_ndims(fid, "ints", &rank) >= 0 && rank == 2);
        hsize_t dims[2] = {};
        H5T_class_t cls = H5T_NO_CLASS;
        size_t size = 0;
        CHECK(H5LTget_dataset_info(fid, "ints", dims, &cls, &size) >= 0);
        CHECK(dims[0] == kRows && dims[1] == kCols && cls == H5T_INTEGER && size == 4);
        int got[kInts];
        std::memset(got, 0, sizeof got);
        CHECK(H5LTread_dataset_int(fid, "ints", got) >= 0);
        for (int i = 0; i < kInts; ++i) CHECK(got[i] == ints[i]);

        // The file holds the type asked for: its bytes, read with no conversion, are the values in big-endian order.
        const hid_t dset = H5Dopen2(fid, "ints", H5P_DEFAULT);
        CHECK(dset >= 0);
        const hid_t ftype = H5Dget_type(dset);
        CHECK(ftype >= 0 && H5Tequal(ftype, H5T_STD_I32BE) > 0);
        CHECK(H5Tclose(ftype) >= 0);
        unsigned char raw[kInts][4];
        CHECK(H5Dread(dset, H5T_STD_I32BE, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0);
        for (int i = 0; i < kInts; ++i) {
            const unsigned u = static_cast<unsigned>(ints[i]);
            CHECK(raw[i][0] == (u >> 24 & 0xff) && raw[i][1] == (u >> 16 & 0xff) && raw[i][2] == (u >> 8 & 0xff) &&
                  raw[i][3] == (u & 0xff));
        }
        CHECK(H5Dclose(dset) >= 0);

        // The parsed type is the one the text describes.
        const hid_t pair = H5Topen2(fid, "pair", H5P_DEFAULT);
        CHECK(pair >= 0 && H5Tget_class(pair) == H5T_COMPOUND && H5Tget_nmembers(pair) == 2);
        const char *names[2] = {"a", "b"};
        const hid_t types[2] = {H5T_STD_I32LE, H5T_IEEE_F64LE};
        for (unsigned m = 0; m < 2; ++m) {
            char *name = H5Tget_member_name(pair, m);
            CHECK(name != nullptr);
            const bool same_name = std::strcmp(name, names[m]) == 0;
            H5free_memory(name);
            CHECK(same_name);
            const hid_t mtype = H5Tget_member_type(pair, m);
            CHECK(mtype >= 0 && H5Tequal(mtype, types[m]) > 0);
            CHECK(H5Tclose(mtype) >= 0);
        }
        CHECK(H5Tget_member_offset(pair, 0) == 0 && H5Tget_member_offset(pair, 1) == 4 && H5Tget_size(pair) == 12);
        CHECK(H5Tclose(pair) >= 0);

        // Every packet, in order, with its contents.
        const hid_t table = H5PTopen(fid, "packets");
        CHECK(table >= 0);
        hsize_t count = 0;
        CHECK(H5PTget_num_packets(table, &count) >= 0 && count == kPackets);
        int read_packets[kPackets] = {};
        CHECK(H5PTread_packets(table, 0, kPackets, read_packets) >= 0);
        for (int i = 0; i < kPackets; ++i) CHECK(read_packets[i] == packets[i]);
        CHECK(H5PTclose(table) >= 0);

        CHECK(H5Fclose(fid) >= 0);
    }

    // The C++ library reads it back too, and throws when asked for what is not there.
    {
        H5::Exception::dontPrint();
        H5::H5File file(path, H5F_ACC_RDONLY);
        H5::DataSet ds = file.openDataSet("ints");
        int got[kInts];
        std::memset(got, 0, sizeof got);
        ds.read(got, H5::PredType::NATIVE_INT);
        for (int i = 0; i < kInts; ++i) CHECK(got[i] == ints[i]);

        bool threw = false;
        try {
            file.openDataSet("missing");
        } catch (const H5::Exception &) {
            threw = true;
        }
        CHECK(threw);
    }
    return 0;
}

int main() {
    // An exception that escapes is a failure too: name it rather than abort.
    try {
        return Run();
    } catch (const H5::Exception &e) {
        std::fprintf(stderr, "%s: %s\n", e.getCFuncName(), e.getCDetailMsg());
        return 1;
    }
}
