package main

arithmetic_imm_w :: proc(parsed: TypeI) -> ARITHMETIC_IMM_INS_W {
	switch parsed.funct3 {
	case 0x0:
		return .ADDIW
	case 0x1:
		return .SLLIW
	case 0x5:
		val := (parsed.imm >> 5) & MASK_7BIT
		switch val {
		case 0x00:
			return .SRLIW
		case 0x20:
			return .SRAIW
		}
	}
	return .RESERVED
}

arithmetic :: proc(funct3, funct7: u32) -> ARITHMETIC_INS {
	switch funct7 {
	case 0x00:
		switch funct3 {
		case 0x0:
			return .ADD
		case 0x1:
			return .SLL
		case 0x2:
			return .SLT
		case 0x3:
			return .SLTU
		case 0x4:
			return .XOR
		case 0x5:
			return .SRL
		case 0x6:
			return .OR
		case 0x7:
			return .AND
		}
	case 0x20:
		switch funct3 {
		case 0x0:
			return .SUB
		case 0x5:
			return .SRA
		}
	case 0x01:
		switch funct3 {
		case 0x0:
			return .MUL
		case 0x1:
			return .MULH
		case 0x2:
			return .MULHSU
		case 0x3:
			return .MULHU
		case 0x4:
			return .DIV
		case 0x5:
			return .DIVU
		case 0x6:
			return .REM
		case 0x7:
			return .REMU
		}
	}
	return .RESERVED
}

addw :: proc(funct3, funct7: u32) -> W_INS {
	switch funct7 {
	case 0x00:
		switch funct3 {
		case 0x0:
			return .ADDW
		case 0x1:
			return .SLLW
		case 0x5:
			return .SRLW
		}
	case 0x20:
		switch funct3 {
		case 0x0:
			return .SUBW
		case 0x5:
			return .SRAW
		}
	case 0x01:
		switch funct3 {
		case 0x0:
			return .MULW
		case 0x4:
			return .DIVW
		case 0x5:
			return .DIVUW
		case 0x6:
			return .REMW
		case 0x7:
			return .REMUW
		}
	}
	return .RESERVED
}
