package main

import "core:fmt"
import "core:strings"
import "emu"

cpu_dump :: proc(b: ^strings.Builder, pc: u64, registers: [32]u64) {
	strings.write_string(b, "\n")
	strings.write_string(b, fmt.tprintf(" pc       %016x\n", pc))

	for i in 0 ..< 8 {
		for j in 0 ..< 4 {
			idx := (i * 4) + j
			name := fmt.tprintf(" %-8s", fmt.tprintf("x%d/%s", idx, emu.RegisterName[idx]))
			entry := fmt.tprintf("%s %16x", name, registers[idx])
			strings.write_string(b, entry)
		}
		strings.write_string(b, "\n")
	}
}

trace_symbol :: proc(b: ^strings.Builder, name: string) {
	strings.write_string(b, "------------------------------------------\n")
	strings.write_string(b, fmt.tprintf("IN: %s\n", name))
}

trace :: proc {
	trace_ins,
	trace_registers,
	trace_mnemonic,
	trace_comment,
}
trace_ins :: proc(b: ^strings.Builder, pc: u64, input: emu.Trace) {
	if input.compressed {
		strings.write_string(b, fmt.tprintf("0x%08x:  %04x    ", pc, input.ins))
		return
	}
	strings.write_string(b, fmt.tprintf("0x%08x:  %08x", pc, input.ins))
}

trace_mnemonic :: proc(b: ^strings.Builder, name: string) {
	strings.write_string(b, fmt.tprintf("          %-24s", name))
}
trace_registers :: proc(b: ^strings.Builder, names: [3]string, n: i64) {
	if len(names[0]) == 0 {return}
	s := names[0]
	for i in 1 ..< 3 {
		name := names[i]
		if len(name) == 0 {break}
		s = fmt.tprintf("%s,%s", s, name)
	}
	if n == 0 {
		strings.write_string(b, fmt.tprintf("%-23s", s))
		return
	}
	strings.write_string(b, fmt.tprintf("%-23s", fmt.tprintf("%s,%d", s, n)))
}
trace_comment :: proc(b: ^strings.Builder, result: u64) {
	if result == 0 {return}
	strings.write_string(b, fmt.tprintf(" # 0x%08x", result))
}

flush :: proc(b: ^strings.Builder) {
	fmt.println(strings.to_string(b^))
	strings.builder_reset(b)
}
