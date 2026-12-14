// Writes a file through HDF5's C++ library, its high-level C library and the high-level C++ packet table, then reads
// it back through the C library.
#include <cstdlib>
#include <string>

#include "H5Cpp.h"
#include "H5PacketTable.h"
#include "hdf5.h"
#include "hdf5_hl.h"

int main() {
    const char *tmp = std::getenv("TEST_TMPDIR");
    const std::string path = std::string(tmp ? tmp : ".") + "/consumer.h5";

    {
        H5::H5File file(path, H5F_ACC_TRUNC);
        hsize_t dims[1] = {4};
        H5::DataSet ds = file.createDataSet("ints", H5::PredType::NATIVE_INT, H5::DataSpace(1, dims));
        const int ints[4] = {1, 2, 3, 4};
        ds.write(ints, H5::PredType::NATIVE_INT);

        const hid_t fid = file.getId();
        // The DDL text goes through the high-level library's generated parser.
        const hid_t pair = H5LTtext_to_dtype("H5T_COMPOUND { H5T_STD_I32LE \"a\"; H5T_IEEE_F64LE \"b\"; }", H5LT_DDL);
        if (pair < 0 || H5Tcommit2(fid, "pair", pair, H5P_DEFAULT, H5P_DEFAULT, H5P_DEFAULT) < 0) return 2;
        H5Tclose(pair);

        FL_PacketTable packets(fid, "packets", H5T_NATIVE_INT, 2);
        for (int i = 0; i < 3; ++i) {
            if (packets.AppendPacket(&i) != 0) return 3;
        }
    }

    const hid_t fid = H5Fopen(path.c_str(), H5F_ACC_RDONLY, H5P_DEFAULT);
    if (fid < 0) return 4;
    int ints[4] = {};
    if (H5LTread_dataset_int(fid, "ints", ints) < 0 || ints[0] != 1 || ints[3] != 4) return 5;
    const hid_t pair = H5Topen2(fid, "pair", H5P_DEFAULT);
    if (pair < 0 || H5Tget_class(pair) != H5T_COMPOUND || H5Tget_nmembers(pair) != 2) return 6;
    H5Tclose(pair);
    hsize_t count = 0;
    const hid_t table = H5PTopen(fid, "packets");
    if (table < 0 || H5PTget_num_packets(table, &count) < 0 || count != 3) return 7;
    H5PTclose(table);
    return H5Fclose(fid) < 0 ? 8 : 0;
}
