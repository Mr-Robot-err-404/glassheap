package emu

import "core:fmt"

OPCODE :: enum u32 {
	LUI              = 0x37,
	AUIPC            = 0x17,
	ADDI             = 0x13,
	ARITHMETIC_IMM_W = 0x1b,
	ARITHMETIC       = 0x33,
	ADDW             = 0x3b,
	SB               = 0x23,
	JAL              = 0x6f,
	JALR             = 0x67,
	LOAD             = 0x3,
	BRANCH           = 0x63,
	UNKNOWN          = 0x00,
}

Action :: enum {
	SEEK,
	JUMP,
	SYSCON,
	ERROR,
}

Error :: union {
	Unimplemented,
}

Unimplemented :: struct {
	pc:     u64,
	ins:    u32,
	opcode: u32,
}

Cpu :: struct {
	registers: [32]u64,
	pc:        u64,
}

Decoded :: struct {
	mnemonic:  string,
	registers: [3]string,
	imm:       i64,
	address:   u64,
	action:    Action,
}

State :: struct {
	pc:       u64,
	snapshot: [32]u64,
	symbol:   Func,
	decoded:  Decoded,
	err:      Error,
	trace:    Trace,
}
Trace :: struct {
	ins:        u32,
	compressed: bool,
}

init :: proc(cpu: ^Cpu, symbols: ^Symbols, header: Header, data: []byte) {
	cpu^ = Cpu {
		pc = header.Entry,
	}
	startup_registers(cpu)
	symbols^ = Symbols {
		funcs = load_sections(header, data),
	}
}

step :: proc(cpu: ^Cpu, symbols: ^Symbols, ram: []byte) -> State {
	idx := cpu.pc - RAM_OFFSET
	ins := read(ram, i32(idx), u32)

	state := State {
		snapshot = cpu.registers,
		pc = cpu.pc,
		trace = Trace{ins = ins},
	}
	seek: u64 = 4

	if fn, ok := lookup(symbols, cpu.pc); ok {
		state.symbol = symbols.funcs[symbols.idx]
	}
	if !is_32_bit(ins) {
		state.trace.ins = ins & 0xFFFF
		state.trace.compressed = true
		ins = decompress_16_bit(u16(ins))
		seek = 2
	}
	decoded := decode_32_bit(ins, cpu, ram)

	switch decoded.action {
	case .SEEK:
		cpu.pc += seek

	case .ERROR:
		state.err = Unimplemented {
			pc     = cpu.pc,
			ins    = state.trace.ins,
			opcode = ins & MASK_7BIT,
		}
	case .JUMP:
	case .SYSCON:
	}
	state.decoded = decoded
	return state
}

decode_32_bit :: proc(ins: u32, cpu: ^Cpu, ram: []byte) -> Decoded {
	opcode := OPCODE(ins & MASK_7BIT)

	switch opcode {
	case .LUI:
		parsed := parse_type_u(ins)
		address := u64(sign_extend(parsed.imm << 12, 32))
		set_register(cpu, parsed.rd, address)
		return decoded("lui", RegisterName[parsed.rd], i64(parsed.imm), address)

	case .AUIPC:
		parsed := parse_type_u(ins)
		imm := sign_extend(parsed.imm << 12, 32)
		address := cpu.pc + u64(imm)
		set_register(cpu, parsed.rd, address)
		return decoded("auipc", RegisterName[parsed.rd], i64(parsed.imm), address)

	case .ADDI:
		parsed := parse_type_i(ins)
		switch I_Funct3(parsed.funct3) {
		case .SLTI:
		case .SLLI:
		case .SLTIU:
		case .XORI:
		case .ORI:

		case .ADDI:
			imm := sign_extend(parsed.imm, 12)
			set_register(cpu, parsed.rd, cpu.registers[parsed.rs1] + u64(imm))
			return decoded("addi", RegisterName[parsed.rd], RegisterName[parsed.rs1], imm)

		case .ANDI:
			imm := sign_extend(parsed.imm, 12)
			set_register(cpu, parsed.rd, cpu.registers[parsed.rs1] & u64(imm))
			return decoded("andi", RegisterName[parsed.rd], RegisterName[parsed.rs1], imm)

		case .SRLI:
			// x[rd] = x[rs1] >>s shamt
			// funct3 0x5 :: imm[11:6]=funct6 (0x10=SRAI arithmetic, 0x00=SRLI logical), imm[5:0]=shamt
			shamt := parsed.imm & MASK_6BIT
			funct6 := (parsed.imm >> 6) & MASK_6BIT
			switch funct6 {
			case 0x10:
				set_register(cpu, parsed.rd, u64(i64(cpu.registers[parsed.rs1]) >> shamt))
				return decoded(
					"srai",
					RegisterName[parsed.rd],
					RegisterName[parsed.rs1],
					i64(shamt),
				)
			case:
				set_register(cpu, parsed.rd, cpu.registers[parsed.rs1] >> shamt)
				return decoded(
					"srli",
					RegisterName[parsed.rd],
					RegisterName[parsed.rs1],
					i64(shamt),
				)
			}
		}

	case .ARITHMETIC_IMM_W:
		parsed := parse_type_i(ins)
		switch arithmetic_imm_w(parsed) {
		case .ADDIW:
			imm := sign_extend(parsed.imm, 12)
			value := sign_extend(u32(cpu.registers[parsed.rs1] + u64(imm)), 32)
			set_register(cpu, parsed.rd, u64(value))
			return decoded("addiw", RegisterName[parsed.rd], RegisterName[parsed.rs1], imm)

		case .SLLIW:
			// x[rd] = sext((x[rs1] << shamt)[31:0])
			shamt := parsed.imm & MASK_5BIT
			value := sign_extend(u32(cpu.registers[parsed.rs1] << shamt), 32)
			set_register(cpu, parsed.rd, u64(value))
			return decoded("slliw", RegisterName[parsed.rd], RegisterName[parsed.rs1], i64(shamt))

		case .SRLIW:
		case .SRAIW:
		case .RESERVED:
		}

	case .ARITHMETIC:
		parsed := parse_type_r(ins)
		switch arithmetic(parsed.funct3, parsed.funct7) {
		case .ADD:
			set_register(cpu, parsed.rd, cpu.registers[parsed.rs1] + cpu.registers[parsed.rs2])
			return decoded(
				"add",
				RegisterName[parsed.rd],
				RegisterName[parsed.rs1],
				RegisterName[parsed.rs2],
				0,
			)
		case .SUB:
		case .SLL:
		case .SLT:
		case .SLTU:
		case .XOR:
		case .SRL:
		case .SRA:
		case .OR:
		case .AND:
		case .MUL:
		case .MULH:
			// x[rd] = (x[rs1] s×s x[rs2]) >>s XLEN
			// NOTE: real shenanigans here casting u64 -> i64 -> i128 to avoid zero extending.

			prod := i128(i64(cpu.registers[parsed.rs1])) * i128(i64(cpu.registers[parsed.rs2]))
			set_register(cpu, parsed.rd, u64(prod >> 64))
			return decoded(
				"mulh",
				RegisterName[parsed.rd],
				RegisterName[parsed.rs1],
				RegisterName[parsed.rs2],
				0,
			)
		case .MULHSU:
		case .MULHU:
		case .DIV:
		case .DIVU:
		case .REM:
		case .REMU:
		case .RESERVED:
		}

	case .ADDW:
		parsed := parse_type_r(ins)
		switch addw(parsed.funct3, parsed.funct7) {
		case .ADDW:
			value := u32(cpu.registers[parsed.rs1] + cpu.registers[parsed.rs2])
			set_register(cpu, parsed.rd, u64(sign_extend(value, 32)))
			return decoded(
				"addw",
				RegisterName[parsed.rd],
				RegisterName[parsed.rs1],
				RegisterName[parsed.rs2],
			)
		case .SUBW:
			value := u32(cpu.registers[parsed.rs1] - cpu.registers[parsed.rs2])
			set_register(cpu, parsed.rd, u64(sign_extend(value, 32)))
			return decoded(
				"subw",
				RegisterName[parsed.rd],
				RegisterName[parsed.rs1],
				RegisterName[parsed.rs2],
			)

		case .SLLW:
		case .SRLW:
		case .SRAW:
		case .MULW:
		case .DIVW:
		case .DIVUW:
		case .REMW:
		case .REMUW:
		case .RESERVED:
		}

	case .JAL:
		parsed := parse_type_j(ins)
		imm := sign_extend(parsed.imm, 21)
		set_register(cpu, parsed.rd, cpu.pc + 4)
		cpu.pc += u64(imm)
		return decoded("jal", RegisterName[parsed.rd], imm, cpu.pc, .JUMP)

	case .JALR:
		// t =pc+4; pc=(x[rs1]+sext(offset))&∼1; x[rd]=t
		parsed := parse_type_i(ins)
		imm := sign_extend(parsed.imm, 12)
		t := cpu.pc + 4
		cpu.pc = ensure_even(cpu.registers[parsed.rs1] + u64(imm))
		set_register(cpu, parsed.rd, t)

		return decoded(
			"jalr",
			RegisterName[parsed.rd],
			RegisterName[parsed.rs1],
			imm,
			cpu.pc,
			.JUMP,
		)

	case .LOAD:
		parsed := parse_type_i(ins)
		switch Load_Funct3(parsed.funct3) {
		case .LB:
		case .LH:
		case .LW:
		case .LBU:
			// x[rd] = M[x[rs1] + sext(offset)][7:0]
			imm := sign_extend(parsed.imm, 12)
			idx := cpu.registers[parsed.rs1] + u64(imm)
			n := read(ram, i32(idx - RAM_OFFSET), u8)
			set_register(cpu, parsed.rd, u64(n))
			return decoded("lbu", RegisterName[parsed.rd], RegisterName[parsed.rs1], imm)

		case .LHU:
		case .LWU:

		case .LD:
			imm := sign_extend(parsed.imm, 12)
			address := cpu.registers[parsed.rs1] + u64(imm)
			idx := i32(address - RAM_OFFSET)
			set_register(cpu, parsed.rd, read(ram, idx, u64))
			return decoded("ld", RegisterName[parsed.rd], RegisterName[parsed.rs1], imm)

		case .RESERVED:
		}

	case .BRANCH:
		parsed := parse_type_b(ins)
		imm := sign_extend(parsed.imm, 13)
		switch B_Funct3(parsed.funct3) {
		case .BEQ:
			//if (x[rs1] == x[rs2]) pc += sext(offset)
			if cpu.registers[parsed.rs1] == cpu.registers[parsed.rs2] {
				cpu.pc += u64(imm)
				return decoded(
					"beq",
					RegisterName[parsed.rs1],
					RegisterName[parsed.rs2],
					imm,
					cpu.pc,
					.JUMP,
				)
			}
			return decoded("beq", RegisterName[parsed.rs1], RegisterName[parsed.rs2], imm)

		case .BNE:
		case .BGE:
			// if (x[rs1] >=s x[rs2]) pc += sext(offset)
			if i64(cpu.registers[parsed.rs1]) >= i64(cpu.registers[parsed.rs2]) {
				cpu.pc += u64(imm)
				return decoded(
					"bge",
					RegisterName[parsed.rs1],
					RegisterName[parsed.rs2],
					imm,
					cpu.pc,
					.JUMP,
				)
			}
			return decoded("bge", RegisterName[parsed.rs1], RegisterName[parsed.rs2], imm)

		case .BLTU:
		case .BGEU:
			// if (x[rs1] >=u x[rs2]) pc += sext(offset)
			if cpu.registers[parsed.rs1] >= cpu.registers[parsed.rs2] {
				cpu.pc += u64(imm)
				return decoded(
					"bgeu",
					RegisterName[parsed.rs1],
					RegisterName[parsed.rs2],
					imm,
					cpu.pc,
					.JUMP,
				)
			}
			return decoded("bgeu", RegisterName[parsed.rs1], RegisterName[parsed.rs2], imm)

		case .BLT:
			if i64(cpu.registers[parsed.rs1]) < i64(cpu.registers[parsed.rs2]) {
				cpu.pc += u64(imm)
				return decoded(
					"blt",
					RegisterName[parsed.rs1],
					RegisterName[parsed.rs2],
					imm,
					cpu.pc,
					.JUMP,
				)
			}
			return decoded("blt", RegisterName[parsed.rs1], RegisterName[parsed.rs2], imm)
		}

	case .SB:
		parsed := parse_type_s(ins)
		funct3 := S_Funct3(parsed.funct3)
		imm := sign_extend(parsed.imm, 12)
		address := cpu.registers[parsed.rs1] + u64(imm)

		switch funct3 {
		case .SB:
			value := u8(cpu.registers[parsed.rs2])
			dec := decoded("sb", RegisterName[parsed.rs2], RegisterName[parsed.rs1], imm)

			switch address {
			case UART:
				fmt.eprintf("%c", value)
			case SYSCON:
				dec.action = .SYSCON
				return dec
			case:
				write_to_memory(ram, address, value)
			}
			return dec

		case .SD:
			dec := decoded("sd", RegisterName[parsed.rs2], RegisterName[parsed.rs1], imm)

			if address == SYSCON {
				dec.action = .SYSCON
				return dec
			}
			write_to_memory(ram, address, cpu.registers[parsed.rs2])
			return dec

		case .SH:
		case .SW:
			dec := decoded("sw", RegisterName[parsed.rs2], RegisterName[parsed.rs1], imm)

			if address == SYSCON {
				dec.action = .SYSCON
				return dec
			}
			write_to_memory(ram, address, u32(cpu.registers[parsed.rs2]))
			return dec
		}

	case .UNKNOWN:
		return Decoded{action = .ERROR}
	}
	return Decoded{action = .ERROR}
}

set_register :: proc(cpu: ^Cpu, rd: u32, value: u64) {
	if rd == 0 {return}
	cpu.registers[rd] = value
}

read :: proc(source: []byte, offset: i32, $T: typeid) -> T {
	end := offset + size_of(T)
	buf := source[offset:end]
	n := cast(^T)raw_data(buf)
	return n^
}

// NOTE: sign extending 1100 from 4 to 8 bits => 1111 1100 :: -4 remains -4 in both cases.
// also :: to work out a negative bit like 1100, invert -> 0011, +1 to magnitude -> 0100 = 4
sign_extend :: proc(n: u32, bits: u32) -> i64 {
	shift := u32(64 - bits)
	return i64(u64(n) << shift) >> shift
}


ensure_even :: proc(bits: u64) -> u64 {
	return bits & ~u64(1)
}

parse_type_b :: proc(ins: u32) -> TypeB {
	imm_12 := (ins >> 31) & MASK_1BIT
	imm_5 := (ins >> 25) & MASK_6BIT
	imm_1 := (ins >> 8) & MASK_4BIT
	imm_11 := (ins >> 7) & MASK_1BIT
	return TypeB {
		funct3 = (ins >> 12) & MASK_3BIT,
		rs1    = (ins >> 15) & MASK_5BIT,
		rs2    = (ins >> 20) & MASK_5BIT,
		imm    = imm_12 << 12 | imm_5 << 5 | imm_1 << 1 | imm_11 << 11,
	}
}

parse_type_r :: proc(ins: u32) -> TypeR {
	return TypeR {
		funct7 = (ins >> 25) & MASK_7BIT,
		rs2    = (ins >> 20) & MASK_5BIT,
		rs1    = (ins >> 15) & MASK_5BIT,
		funct3 = (ins >> 12) & MASK_3BIT,
		rd     = (ins >> 7) & MASK_5BIT,
	}
}

parse_type_s :: proc(ins: u32) -> TypeS {
	imm_5 := (ins >> 25) & MASK_7BIT
	imm := (ins >> 7) & MASK_5BIT
	return TypeS {
		funct3 = (ins >> TYPE_S_FUNCT3_SHIFT) & MASK_3BIT,
		rs1    = (ins >> TYPE_S_RS1_SHIFT) & MASK_5BIT,
		rs2    = (ins >> TYPE_S_RS2_SHIFT) & MASK_5BIT,
		imm    = (imm_5 << 5) | imm,
	}
}

parse_type_j :: proc(ins: u32) -> TypeJ {
	imm_20 := (ins >> 31) & MASK_1BIT
	imm_10_1 := (ins >> 21) & MASK_10BIT
	imm_11 := (ins >> 20) & MASK_1BIT
	imm_19_12 := (ins >> 12) & MASK_8BIT

	return TypeJ {
		rd  = (ins >> TYPE_J_RD_SHIFT) & MASK_5BIT,
		imm = (imm_20 << 20) | (imm_10_1 << 1) | (imm_11 << 11) | (imm_19_12 << 12),
	}
}

parse_type_i :: proc(ins: u32) -> TypeI {
	return TypeI {
		rd     = (ins >> TYPE_I_RD_SHIFT) & MASK_5BIT,
		funct3 = (ins >> TYPE_I_FUNCT3_SHIFT) & MASK_3BIT,
		rs1    = (ins >> TYPE_I_RS1_SHIFT) & MASK_5BIT,
		imm    = (ins >> TYPE_I_IMM_SHIFT) & MASK_12BIT,
	}
}

parse_type_u :: proc(ins: u32) -> TypeU {
	return TypeU {
		rd  = (ins >> 7) & MASK_5BIT,
		imm = (ins >> 12) & MASK_20BIT,
	}
}

lookup :: proc(symbols: ^Symbols, pc: u64) -> (Func, bool) {
	current := symbols.funcs[symbols.idx]
	if pc >= current.lo && pc < current.hi {return current, true}

	for i in 0 ..< len(symbols.funcs) {
		fn := symbols.funcs[i]

		if pc >= fn.lo && pc < fn.hi {
			symbols.idx = i
			return fn, true
		}
	}
	return Func{}, false
}

write_to_memory :: proc {
	write_u8_to_memory,
	write_u32_to_memory,
	write_u64_to_memory,
}

write_u8_to_memory :: proc(ram: []byte, address: u64, value: u8) {
	idx := address - RAM_OFFSET
	ram[idx] = value
}

write_u32_to_memory :: proc(ram: []byte, address: u64, value: u32) {
	idx := address - RAM_OFFSET
	for i: u64 = 0; i < 4; i += 1 {
		n := i * 8
		ram[idx + i] = u8(value >> n)
	}
}

write_u64_to_memory :: proc(ram: []byte, address: u64, value: u64) {
	idx := address - RAM_OFFSET
	for i: u64 = 0; i < 8; i += 1 {
		n := i * 8
		ram[idx + i] = u8(value >> n)
	}
}

startup_registers :: proc(cpu: ^Cpu) {
	// NOTE: aligns with QEMU startup state
	cpu.registers[5] = 0x80000000 // jump target the ROM used
	cpu.registers[11] = 0x87e00000 // device tree address
	cpu.registers[12] = 0x1028 // ROM leftover
}

decoded :: proc {
	decoded_1,
	decoded_2,
	decoded_3,
}
decoded_1 :: proc(
	mnemonic: string,
	r0: string,
	imm: i64 = 0,
	address: u64 = 0,
	action: Action = .SEEK,
) -> Decoded {
	return Decoded {
		mnemonic  = mnemonic,
		registers = {r0, "", ""},
		imm       = imm,
		address   = address,
		action    = action,
	}
}
decoded_2 :: proc(
	mnemonic: string,
	r0: string,
	r1: string,
	imm: i64 = 0,
	address: u64 = 0,
	action: Action = .SEEK,
) -> Decoded {
	return Decoded {
		mnemonic  = mnemonic,
		registers = {r0, r1, ""},
		imm       = imm,
		address   = address,
		action    = action,
	}
}

decoded_3 :: proc(
	mnemonic: string,
	r0: string,
	r1: string,
	r2: string,
	imm: i64 = 0,
	address: u64 = 0,
	action: Action = .SEEK,
) -> Decoded {
	return Decoded {
		mnemonic  = mnemonic,
		registers = {r0, r1, r2},
		imm       = imm,
		address   = address,
		action    = action,
	}
}

is_32_bit :: proc(ins: u32) -> bool {
	return ins & 0x3 == 0x3
}
