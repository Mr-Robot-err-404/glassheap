package guest

import "base:intrinsics"

UART :: uintptr(0x10000000)
SYSCON :: uintptr(0x100000)
POWEROFF :: 0x5555

@(export)
kmain :: proc "c" () {
	print_string("hello world\n")
	power_off()
}

put_char :: proc "c" (char: u8) {
	intrinsics.volatile_store(cast(^u8)UART, char)
}

print_string :: proc "c" (s: string) {
	for i in 0 ..< len(s) {
		put_char(s[i])
	}
}

power_off :: proc "c" () {
	intrinsics.volatile_store(cast(^u32)SYSCON, POWEROFF)
}
