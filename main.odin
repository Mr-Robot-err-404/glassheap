package main

import "core:fmt"
import "core:os"
import "core:strings"
import "emu"

main :: proc() {
	switch {
	case len(os.args) <= 1:
		fmt.println("usage: cpu|decode")
		os.exit(1)
	case os.args[1] == "decode":
		return
	case os.args[1] != "cpu":
		fmt.panicf("invalid command: %s", os.args[1])
	}
	path := "build/hi/glassheap.elf"
	if len(os.args) > 2 {
		path = os.args[2]
	}
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.panicf("failed to read elf %s: %w", path, err)
	}
	header := emu.load_header(data)

	ram := make([]byte, emu.RAM_SIZE)
	defer delete(ram)
	emu.load_ram(header, data, ram)

	cpu: emu.Cpu
	symbols: emu.Symbols
	emu.init(&cpu, &symbols, header, data)

	current, _ := emu.lookup(&symbols, emu.RAM_OFFSET)

	b := strings.Builder{}
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	for {
		idx := cpu.pc - emu.RAM_OFFSET
		ins := emu.read(ram, i32(idx), u32)
		seek: u64 = 4
		snapshot := cpu.registers
		pc := cpu.pc

		if fn, ok := emu.lookup(&symbols, cpu.pc); ok {
			if current.name != symbols.funcs[symbols.idx].name {
				current = symbols.funcs[symbols.idx]
				trace_symbol(&b, current.name)
			}
		}
		if !is_32_bit(ins) {
			trace(&b, cpu.pc, u16(ins))
			ins = emu.decompress_16_bit(u16(ins))
			seek = 2
		} else {
			trace(&b, cpu.pc, ins)
		}
		decoded := emu.decode_32_bit(ins, &cpu, ram)

		if len(decoded.panic) > 0 {
			flush(&b)
			fmt.println(decoded.panic)
			panic("nope")
		}
		trace(&b, decoded.mnemonic)
		trace(&b, decoded.registers, decoded.imm)
		trace(&b, decoded.address)

		cpu_dump(&b, pc, snapshot)
		flush(&b)

		if decoded.jump {
			continue
		}
		if decoded.syscon {
			fmt.println("received syscon")
			os.exit(0)
		}
		cpu.pc += seek
	}
}

is_32_bit :: proc(ins: u32) -> bool {
	return ins & 0x3 == 0x3
}
