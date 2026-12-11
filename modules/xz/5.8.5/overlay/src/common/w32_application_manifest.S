/* The resource section that common_w32res.rc gives a program, holding its manifest alone:
 * RT_MANIFEST (24), named CREATEPROCESS_MANIFEST_RESOURCE_ID (1), in the language that file's
 * LANGUAGE line sets (0x409). Each directory table is 16 bytes and each entry 8; an entry's high
 * bit marks a subdirectory, and the data entry gives the data's RVA. W32_APPLICATION_MANIFEST
 * names the file to embed. */
	.section .rsrc, "dr"
	.balign 4
root:
	.long 0, 0
	.short 0, 0, 0, 1
	.long 24, 0x80000000 + (type_dir - root)
type_dir:
	.long 0, 0
	.short 0, 0, 0, 1
	.long 1, 0x80000000 + (name_dir - root)
name_dir:
	.long 0, 0
	.short 0, 0, 0, 1
	.long 0x409, data_entry - root
data_entry:
	.rva manifest
	.long manifest_end - manifest, 0, 0
	.balign 4
manifest:
	.incbin W32_APPLICATION_MANIFEST
manifest_end:
