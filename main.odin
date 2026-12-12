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
		state := emu.step(&cpu, &symbols, ram)

		if state.symbol.name != current.name {
			trace_symbol(&b, state.symbol.name)
			current = state.symbol
		}
		if state.err != nil {
			flush(&b)
			switch e in state.err {
			case emu.Unimplemented:
				fmt.panicf(
					"instruction not implemented: %08x, opcode: %08x, pc: %16x",
					e.ins,
					e.opcode,
					e.pc,
				)
			}
		}
		trace(&b, state.pc, state.trace)
		trace(&b, state.decoded.mnemonic)
		trace(&b, state.decoded.registers, state.decoded.imm)
		trace(&b, state.decoded.address)

		cpu_dump(&b, state.pc, state.snapshot)
		flush(&b)

		if state.decoded.action == emu.Action.SYSCON {
			fmt.println("received syscon")
			os.exit(0)
		}
	}
}
