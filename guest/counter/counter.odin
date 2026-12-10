package guest

import "base:intrinsics"

UART :: uintptr(0x10000000)
SYSCON :: uintptr(0x100000)
POWEROFF :: 0x5555

@(export)
kmain :: proc "c" () {
	print_string("add range :: 1 -> 5\n")

	n := 0
	for i in 1 ..= 5 {
		n += i
	}
	put_int(n)
	put_char('\n')
	power_off()
}

// NOTE: bare metal problems require bare metal solutions
put_int :: proc "c" (n: int) {
	if n > 9 {
		put_int(n / 10)
	}
	put_char('0' + u8(n % 10))
}

print_string :: proc "c" (s: string) {
	for i in 0 ..< len(s) {
		put_char(s[i])
	}
}

put_char :: proc "c" (char: u8) {
	intrinsics.volatile_store(cast(^u8)UART, char)
}

power_off :: proc "c" () {
	intrinsics.volatile_store(cast(^u32)SYSCON, POWEROFF)
}
