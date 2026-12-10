package main

import "core:fmt"
import "core:strings"

compare :: proc(qemu: [dynamic]Snapshot, emulator: [dynamic]Snapshot) {
	b := strings.Builder{}
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	for i in 0 ..< 10 {
		snap := qemu[i]
		strings.write_string(&b, fmt.tprintf("\n%s\n", snap.ins))
		cpu_dump(&b, snap.pc, snap.registers)
	}
	strings.write_string(&b, "----------------------------------------\n")
	strings.write_string(&b, "----------------------------------------\n")

	for i in 0 ..< 10 {
		snap := emulator[i]
		strings.write_string(&b, fmt.tprintf("\n%s", snap.ins))
		cpu_dump(&b, snap.pc, snap.registers)
	}
	fmt.println(strings.to_string(b))
}

cpu_dump :: proc(b: ^strings.Builder, pc: u64, registers: [32]u64) {
	strings.write_string(b, "\n")
	strings.write_string(b, fmt.tprintf(" pc       %016x\n", pc))

	for i in 0 ..< 8 {
		for j in 0 ..< 4 {
			idx := (i * 4) + j
			name := fmt.tprintf(" %-8s", fmt.tprintf("x%d/%s", idx, RegisterName[idx]))
			entry := fmt.tprintf("%s %16x", name, registers[idx])
			strings.write_string(b, entry)
		}
		strings.write_string(b, "\n")
	}
}

RegisterName := [32]string {
	"zero",
	"ra",
	"sp",
	"gp",
	"tp",
	"t0",
	"t1",
	"t2",
	"s0",
	"s1",
	"a0",
	"a1",
	"a2",
	"a3",
	"a4",
	"a5",
	"a6",
	"a7",
	"s2",
	"s3",
	"s4",
	"s5",
	"s6",
	"s7",
	"s8",
	"s9",
	"s10",
	"s11",
	"t3",
	"t4",
	"t5",
	"t6",
}
