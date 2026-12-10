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

	qemu_history := history(&qemu)
	emulator_history := history(&emulator)

	for i in 0 ..< len(qemu_history) {
		if qemu_history[i].pc == emulator_history[0].pc {
			remove_range(&qemu_history, 0, i)
			break
		}
	}
	if qemu_history[0].pc != emulator_history[0].pc {panic("initial pc values do not match")}

	for i := 0; i < len(qemu_history) && i < len(emulator_history); i += 1 {
		if qemu_history[i].pc != emulator_history[i].pc {
			fmt.printfln("pc mismatch")
			fmt.printfln("QEMU      :: %016x :: %-50s", qemu_history[i].pc, qemu_history[i].ins)
			fmt.printfln(
				"GLASSHEAP :: %016x :: %-50s",
				emulator_history[i].pc,
				emulator_history[i].ins,
			)
			fmt.println("\nprevious step")
			fmt.printfln(
				"QEMU      :: %016x :: %-50s",
				qemu_history[i - 1].pc,
				qemu_history[i - 1].ins,
			)
			fmt.printfln(
				"GLASSHEAP :: %016x :: %-50s",
				emulator_history[i - 1].pc,
				emulator_history[i - 1].ins,
			)
			os.exit(0)
		}
		for j in 0 ..< 32 {
			if qemu_history[i].registers[j] != emulator_history[i].registers[j] {
				reg := fmt.printfln("register mismatch :: x%d/%s", j, RegisterName[j])
				fmt.printfln(
					"QEMU      :: %016x :: %-50s",
					qemu_history[i].registers[j],
					qemu_history[i].ins,
				)
				fmt.printfln(
					"GLASSHEAP :: %016x :: %-50s",
					emulator_history[i].registers[j],
					emulator_history[i].ins,
				)
				fmt.println("\nprevious step:")
				fmt.printfln(
					"QEMU      :: %016x :: %-50s",
					qemu_history[i - 1].registers[j],
					qemu_history[i - 1].ins,
				)
				fmt.printfln(
					"GLASSHEAP :: %016x :: %-50s",
					emulator_history[i - 1].registers[j],
					emulator_history[i - 1].ins,
				)
				os.exit(0)
			}
		}
	}
	fmt.println("glassheap matches QEMU output")
}

history :: proc(input: ^string) -> [dynamic]Snapshot {
	history := make([dynamic]Snapshot, context.allocator)
	snap: Snapshot

	for line in strings.split_lines_iterator(input) {
		curr := strings.trim_space(line)
		if len(curr) == 0 {continue}

		switch kind(curr) {
		case .NOTHING:
			continue
		case .INS:
			snap.ins = curr

		case .PC:
			fields := strings.fields(curr)
			pc, ok := strconv.parse_u64(fields[1], 16)
			if !ok {panic("pc: failed to parse hex")}
			snap.pc = pc

		case .REG:
			registers, offset := parse_registers(curr)
			for i in 0 ..< 4 {
				snap.registers[i + offset] = registers[i]
			}
			if offset == 28 {
				append(&history, snap)
				snap = Snapshot{}
			}
		}
	}
	return history
}

parse_registers :: proc(input: string) -> ([4]u64, int) {
	registers: [4]u64
	fields := strings.fields(input)
	idx := strings.index_rune(fields[0], '/')

	sub := fields[0][1:idx]
	offset, ok := strconv.parse_int(sub)
	if !ok {fmt.panicf("parse offset: %s", sub)}

	for i := 1; i < len(fields); i += 2 {
		hex, ok := strconv.parse_u64(fields[i], 16)
		if !ok {fmt.panicf("parse register field: %s", fields[i])}
		j := i / 2
		registers[j] = hex
	}
	return registers, offset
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
