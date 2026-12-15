# Why the hell am I building a CPU emulator?

Two months ago, I stumbled across this article on [The Green Tea Garbage Collector](https://go.dev/blog/greenteagc): a wonderful deep dive into Go's performant approach to garbage collection. The author kindly included visuals that compared two different approaches in navigating the machine's memory. I was captivated by the idea of opening the black box of memory: how would I build my own garbage collector and visualise it? What do memory leaks actually look like in real-time?

To transform this black box into a glass box, I realised that it wasn't completely absurd to just OWN the machine that executes the program: controlling the machine meant emulating the CPU and memory. Had I chosen arm64 or worse, the x86_64 architecture, I would be in for a very long journey. But I soon discovered a more recent architecture known as RISC-V, created in 2010. Not only does it avoid decades of legacy baggage, it also has a consistent encoding format and a minimal instruction set (about 40 instructions are enough to run a small compiled program). The journey of building a RISC-V emulator had begun.

## The starting point: a compiled ELF executable

What I had always taken for granted up until this point as a programmer was the ability to simply execute a compiled program. But going forward from here, I am on my own. 

The source of truth for my emulator output is QEMU: it can already emulate many CPU architectures for real world usage, including RISC-V. So why not just use QEMU instead of building my own? QEMU is yet another black box: I can see its output, but have no control over the internal system. The goal of this project is to gain deeper understanding: I would emerge none the wiser through QEMU alone.

I start with a simple "guest" program: Odin code that compiles to RISC-V as an ELF file. The emulator program then parses the ELF as its starting input, copies the instructions into its RAM, and performs the task of a CPU (more on that soon).

Here is the first guest program: 

```odin
package guest

import "base:intrinsics"

UART :: uintptr(0x10000000)
SYSCON :: uintptr(0x100000)
POWEROFF :: 0x5555

@(export)
kmain :: proc "c" () {
	print_string("Hellope!")
	power_off()
}

put_char :: proc "c" (char: u8) {
	intrinsics.volatile_store(cast(^u8)UART, char)
}

print_string :: proc "c" (s: string) {
	for i in 0 ..< len(s) {
		put_char(s[i])
	}
}

power_off :: proc "c" () {
	intrinsics.volatile_store(cast(^u32)SYSCON, POWEROFF)
}
```
Odin programmers will already notice that this looks nothing like typical Odin code. The reason is that my emulator program can't handle syscalls yet, so there's no operating system for the guest program to call on: everything is bare metal for now. Every procedure is marked as "c" to avoid Odin's context system, and I don't even have the luxury of printing to stdout: that also needs an operating system. I have to make do with the primitive UART address for getting characters on the screen.

```
@(export) :: keeps kmain visible to the linker.
UART      :: storing a byte at this address prints to the terminal.
SYSCON    :: storing 0x5555 here powers off the machine.
```

### Compile steps

Odin build command:

`odin build hellope.odin -file -target:freestanding_riscv64 -build-mode:obj -no-crt -no-entry-point -default-to-nil-allocator -use-single-module`

```
-target:freestanding_riscv64 :: RISC-V machine code with no OS assumed.
-no-crt -no-entry-point      :: No C runtime and no Odin startup code, both require an OS.
-default-to-nil-allocator    :: Odin's default allocators also expect an OS.
-build-mode:obj              :: Output an object file rather than an executable, which the linker will finish.
-use-single-module           :: Emit one object file instead of one per unit.
```

With no C runtime, nothing prepares the CPU before kmain, so this assembly code replaces it: 

```asm
.section .text.boot	        # for the linker to group code at starting address
.global _start	                # exports _start for the linker to mark as the entrypoint
_start:
	la sp, _stack_top       # sets the stack pointer to _stack_top (defined by linker)
	call kmain              # the guest program's entrypoint
hang:
	j hang                  # if kmain returns, this continues looping instead of executing garbage
```

Next, llvm-mc takes that assembly file and turns it into an object file for the linker:

`llvm-mc -triple=riscv64 -mattr=+m,+f,+d -filetype=obj boot.s -o boot.o`

Finally, the linker joins both object files into one ELF executable. Its instructions:

```ld
ENTRY(_start)

MEMORY {
    RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 4M
}

SECTIONS {
    . = 0x80000000;
    .text : { *(.text.boot) *(.text*) } > RAM
    .rodata : { *(.rodata*) } > RAM
    .data : { *(.data*) } > RAM
    .bss : { *(.bss*) } > RAM
    . = ALIGN(16);
    _stack_top = . + 0x10000;
}
```
Why use `0x80000000` as the RAM starting address? This is to match QEMU's convention.

```
*(.text.boot)            :: Puts _start first in the program.
.rodata / .data / .bss   :: Constants and initialised / zeroed globals.
_stack_top = . + 0x10000 :: Stack size of 64KB: as the stack grows, the stack pointer approaches the program's end address.
```

Running the linker:

`ld.lld -T link.ld hellope.o boot.o -o hellope.elf --defsym __tls_get_addr=0x80000000`

```
--defsym __tls_get_addr=0x80000000 :: gives a C runtime helper a placeholder address.
```

The result is an ELF executable. Running it on QEMU:

```console
$ qemu-system-riscv64 -machine virt -nographic -bios none -kernel hellope.elf
Hellope!
```

## Building the CPU emulator

The entire state of the machine turns out to be incredibly simple: a fixed chunk of RAM, 32 registers and a program counter:

```odin
RAM_SIZE :: 4 * 1024 * 1024 // 4MB

Cpu :: struct {
    registers: [32]u64,
    pc:        u64,
}
ram := make([]byte, RAM_SIZE)
```

### Loading RAM from the ELF file

Binary formats are usually well structured, and ELF is no different. Its first 64 bytes contain the file header, which will give us the location of data chunks to load into RAM:

```odin
package main

import "core:os"

ELF_HEADER_OFFSET :: enum i32 {
	ENTRY     = 0x18,
	PHOFF     = 0x20,
	PHENTSIZE = 0x36,
	PHNUM     = 0x38,
}

Header :: struct {
	Entry:     u64,
	Phoff:     u64,
	Phnum:     u16,
}

main :: proc() {
	data, err := os.read_entire_file("hellope.elf", context.allocator)
	if err != nil {panic("nope")}

	header := Header {
		Entry     = read(data, i32(ELF_HEADER_OFFSET.ENTRY), u64),
		Phoff     = read(data, i32(ELF_HEADER_OFFSET.PHOFF), u64),
		Phnum     = read(data, i32(ELF_HEADER_OFFSET.PHNUM), u16),
	}
}

read :: proc(source: []byte, offset: i32, $T: typeid) -> T {
	end := offset + size_of(T)
	buf := source[offset:end]
	n := cast(^T)raw_data(buf)
	return n^
}
```

`read` is a helper that interprets bytes as an unsigned integer, usually in the range u16 -> u64. Since ELF uses little-endian for storing bytes, this works fine.

Once the file header has been read, I can now iterate through the program headers. The only header type we care about is `TYPE_PT_LOAD`, which describes a data chunk to be loaded into RAM.

```odin
RAM_OFFSET :: 0x80000000
TYPE_PT_LOAD :: 1

PROGRAM_HEADER :: enum i32 {
	TYPE   = 0,     
	OFFSET = 8,	// index in the ELF file
	VADDR  = 16,	// RAM address to target
	FILESZ = 32,    // size of the data chunk
}

PLoad :: struct {
	Offset: u64,
	Vaddr:  u64,
	Filesz: u64,
}

load_ram :: proc(header: Header, data: []byte, ram: []byte) {
	phent_size := read(data, i32(ELF_HEADER_OFFSET.PHENTSIZE), u16)
	size := u64(phent_size)
	end := header.Phoff + (size * u64(header.Phnum))

	for i := header.Phoff; i < end; i += size {
		buf := data[i:i + size]

		type := read(buf, i32(PROGRAM_HEADER.TYPE), u32)
		if type != TYPE_PT_LOAD {continue}

		load := PLoad {
			Offset = read(buf, i32(PROGRAM_HEADER.OFFSET), u64),
			Vaddr  = read(buf, i32(PROGRAM_HEADER.VADDR), u64),
			Filesz = read(buf, i32(PROGRAM_HEADER.FILESZ), u64),
		}
		idx := load.Vaddr - RAM_OFFSET
		copy(ram[idx:idx + load.Filesz], data[load.Offset:load.Offset + load.Filesz])
	}
}
```

And main becomes:

```odin
main :: proc() {
	data, err := os.read_entire_file("hellope.elf", context.allocator)
	if err != nil {panic("nope")}

	header := Header {
		Entry     = read(data, i32(ELF_HEADER_OFFSET.ENTRY), u64),
		Phoff     = read(data, i32(ELF_HEADER_OFFSET.PHOFF), u64),
		Phnum     = read(data, i32(ELF_HEADER_OFFSET.PHNUM), u16),
	}
	ram := make([]byte, RAM_SIZE)
	load_ram(header, data, ram)

	cpu := Cpu{
		pc = header.Entry,
	}
}
```

That's it! We are already done with the ELF file, and can move on to implementing the core machine loop.

### Fetch, Decode, Execute, Repeat

```odin
for {
	idx := cpu.pc - RAM_OFFSET
	ins := read(ram, i32(idx), u32)
	// TODO: decode & execute instruction
	cpu.pc += 4
}
```

This is the core loop: read a 32-bit instruction `ins` from RAM at the `pc` value, decode, execute then move the pc forward by 4 bytes.
In order to decode instructions, we have to understand the RISC-V formats, and use [this RISC-V instruction reference](https://msyksphinz-self.github.io/riscv-isadoc/html/rvi.html) to execute an instruction.

A sensible way to get going is to look at the first few instructions emitted from llvm's object dump: 

```console
$ llvm-objdump -d --start-address=0x80000000 hellope.elf | head -11

Disassembly of section .text:

0000000080000000 <_start>:
80000000: 00011117      auipc   sp, 0x11
80000004: e8010113      addi    sp, sp, -0x180
80000008: 00000097      auipc   ra, 0x0
8000000c: 022080e7      jalr    0x22(ra) <kmain>
```

The goal is to take the first 32-bit instruction, `0x00011117`, and from the bits alone, derive that `auipc` is the correct instruction. 

### Instruction attributes and formats

- OPCODE :: the first value to extract which defines the instruction or its wider category. Always the lowest 7 bits.
- Format :: derived from the OPCODE, this defines how the bits are laid out as one of 6 types: R, I, S, B, U, J.
- Fields :: extract `rd`, `rs1`, `funct3`, `funct7` and `imm` from the format (if applicable), used to execute the instruction's rule.
- FUNCT3 :: often used to narrow down the exact instruction if the OPCODE is a category.

In the case of `auipc`, the opcode maps directly to the instruction, rather than a category. 
The format is of Type-U, which the spec defines as follows: 

```
add upper immediate to pc

 31                          12 11           7 6             0
┌──────────────────────────────┬──────────────┬───────────────┐
│          imm[31:12]          │      rd      │    opcode     │
└──────────────────────────────┴──────────────┴───────────────┘

x[rd] = pc + sext(immediate[31:12] << 12)
```

- `x`    :: our machine's `[32]u64` registers.
- `rd`   :: index to one of our machine's registers.
- `sext` :: the spec likes to mention this A LOT... It means `sign extend` ya filthy animal.

```odin
import "core:fmt"

OPCODE :: enum u32 {
	OP_IMM = 0x13,
	AUIPC  = 0x17,
	JALR   = 0x67,
}
MASK_5BIT :: u32(0x1F)
MASK_7BIT :: u32(0x7F)
MASK_20BIT :: u32(0xFFFFF)

Decoded :: struct {
	mnemonic:  string,
	register:  string,
	imm:       i64,
	address:   u64,
}
TypeU :: struct {
	rd:  u32,
	imm: u32,
}

decode :: proc(ins: u32, cpu: ^Cpu) -> Decoded {
	opcode := OPCODE(ins & MASK_7BIT)
	switch opcode {
		case .OP_IMM:
		case .AUIPC:
			// x[rd] = pc + sext(immediate[31:12] << 12)
			parsed := parse_type_u(ins)
			imm := sign_extend(parsed.imm << 12, 32)
			address := cpu.pc + u64(imm)
			cpu.registers[parsed.rd] = address
			return Decoded{
				mnemonic = "auipc",
				register = RegisterName[parsed.rd],
				address  = address,
				imm      = i64(parsed.imm),
			}
		case .JALR:
	}
	fmt.panicf("unimplemented instruction: %x", ins)
}

parse_type_u :: proc(ins: u32) -> TypeU {
	return TypeU {
		rd  = (ins >> 7) & MASK_5BIT,
		imm = (ins >> 12) & MASK_20BIT,
	}
}

// example: sign extending 1100 from 4 to 8 bits => 1111 1100 :: -4 remains -4 in both cases.
sign_extend :: proc(n: u32, bits: u32) -> i64 {
	shift := u32(64 - bits)
	return i64(u64(n) << shift) >> shift
}

RegisterName := [32]string {"zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7", "s2", "s3", "s4", "s5", "s6", "s7", "s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6"} 
```

The final main becomes:

```odin
main :: proc() {
	data, err := os.read_entire_file("hellope.elf", context.allocator)
	if err != nil {panic("nope")}

	header := Header {
		Entry = read(data, i32(ELF_HEADER_OFFSET.ENTRY), u64),
		Phoff = read(data, i32(ELF_HEADER_OFFSET.PHOFF), u64),
		Phnum = read(data, i32(ELF_HEADER_OFFSET.PHNUM), u16),
	}
	ram := make([]byte, RAM_SIZE)
	load_ram(header, data, ram)

	cpu := Cpu {
		pc = header.Entry,
	}
	for {
		idx := cpu.pc - RAM_OFFSET
		ins := read(ram, i32(idx), u32)
		dec := decode(ins, &cpu)
		fmt.printfln( "0x%08x:  %08x  %s %s,%d  # 0x%08x", cpu.pc, ins, dec.mnemonic, dec.register, dec.imm, dec.address)
		cpu.pc += 4
	}
}
```

```console
$ odin run .
0x80000000:  00011117  auipc sp,17  # 0x80011000
panic: unimplemented instruction: e8010113
```

`auipc` now works, but `addi` and dozens more need to be implemented before "Hellope!" shows up... all to be continued in part two. 

**Have I just written the first "Hello, World" tutorial that fails to print "Hello, World"?**
