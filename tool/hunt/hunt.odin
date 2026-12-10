package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

Snapshot :: struct {
	ins:       string,
	pc:        u64,
	registers: [32]u64,
}

Kind :: enum {
	INS,
	PC,
	REG,
	NOTHING,
}

main :: proc() {
	if len(os.args) < 3 {
		fmt.println("usage: hunt <qemu-trace> <emulator-trace>")
		os.exit(1)
	}
	qemu_path := os.args[1]
	emulator_path := os.args[2]

	qemu := read_file(qemu_path)
	emulator := read_file(emulator_path)
}

history :: proc(input: ^string) -> [dynamic]Snapshot {
	history := make([dynamic]Snapshot, context.allocator)
	snap: Snapshot

	for line in strings.split_lines_iterator(input) {
		curr := strings.trim_space(line)
		if len(curr) == 0 {continue}

		switch kind(curr) {
		case .INS:
			snap.ins = curr

		case .PC:
			fields := strings.fields(curr)
			pc, ok := strconv.parse_u64(fields[1], 16)
			if !ok {panic("pc: failed to parse hex")}
			snap.pc = pc

		case .REG:
		case .NOTHING:
		}
	}
	return history
}

parse_registers :: proc(input: string) -> [4]u64 {
	registers: [4]u64
	return registers
}

kind :: proc(line: string) -> Kind {
	if strings.starts_with(line, "0x") {return .INS}
	if strings.starts_with(line, "pc") {return .PC}
	if strings.starts_with(line, "x") {return .REG}
	return .NOTHING
}

read_file :: proc(path: string) -> string {
	b, err := os.read_entire_file(path, context.allocator)
	if err != nil {fmt.panicf("read %s: %v", path, err)}
	return string(b)
}
