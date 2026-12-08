package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

Step :: struct {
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

	qemu_steps := build_steps(&qemu)
	emulator_steps := build_steps(&emulator)

	if len(emulator_steps) == 0 {
		fmt.println("no steps in", emulator_path)
		os.exit(1)
	}

	start := 0
	for start < len(qemu_steps) && qemu_steps[start].pc != emulator_steps[0].pc {
		start += 1
	}
	q := qemu_steps[start:]
	e := emulator_steps[:]

	n := min(len(q), len(e))
	for i in 0 ..< n {
		if q[i].pc != e[i].pc {
			report(i, q, e)
			fmt.printf("  pc     qemu %016x  mine %016x\n", q[i].pc, e[i].pc)
			os.exit(1)
		}
		for r in 0 ..< 32 {
			if q[i].registers[r] != e[i].registers[r] {
				report(i, q, e)
				fmt.printf(
					"  x%-5d qemu %016x  mine %016x\n",
					r,
					q[i].registers[r],
					e[i].registers[r],
				)
				os.exit(1)
			}
		}
	}
	fmt.printf("match: %d steps (qemu %d, mine %d)\n", n, len(q), len(e))
}

report :: proc(i: int, q, e: []Step) {
	fmt.printf("mismatch at step %d\n", i)
	if i > 0 {
		fmt.printf("  last ran (qemu)  %s\n", q[i - 1].ins)
		fmt.printf("  last ran (mine)  %s\n", e[i - 1].ins)
	}
	fmt.printf("  now at           %s\n", e[i].ins)
}

build_steps :: proc(dump: ^string) -> [dynamic]Step {
	steps := make([dynamic]Step)
	seen := make(map[u64]string)
	defer delete(seen)

	for line in strings.split_lines_iterator(dump) {
		str := strings.trim_space(line)
		switch kind(str) {
		case .INS:
			addr := strings.trim_suffix(strings.fields(str)[0], ":")
			if pc, ok := strconv.parse_u64_of_base(addr[2:], 16); ok {
				seen[pc] = str
			}
		case .PC:
			fields := strings.fields(str)
			pc, _ := strconv.parse_u64_of_base(fields[1], 16)
			append(&steps, Step{pc = pc, ins = seen[pc]})

		case .REG:
			if len(steps) == 0 {continue}
			step := &steps[len(steps) - 1]
			fields := strings.fields(str)

			for j := 0; j + 1 < len(fields); j += 2 {
				name := fields[j]
				slash := strings.index_byte(name, '/')
				idx, _ := strconv.parse_int(name[1:slash])
				value, _ := strconv.parse_u64_of_base(fields[j + 1], 16)
				step.registers[idx] = value
			}
		case .NOTHING:
		}
	}
	return steps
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
