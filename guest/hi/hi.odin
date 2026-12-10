package guest

import "base:intrinsics"

UART :: uintptr(0x10000000)
SYSCON :: uintptr(0x100000)
POWEROFF :: 0x5555

@(export)
kmain :: proc "c" () {
	put_char('h')
	put_char('i')
	put_char('\n')
	power_off()
}

put_char :: proc "c" (char: u8) {
	intrinsics.volatile_store(cast(^u8)UART, char)
}

power_off :: proc "c" () {
	intrinsics.volatile_store(cast(^u32)SYSCON, POWEROFF)
}
