--> Why the hell am I building a CPU emulator?

Two months ago, I stumbled across this article on [The Green Tea Garbage Collector](https://go.dev/blog/greenteagc): a wonderful deep dive into Go's performant approach to garbage collection. The author kindly included visuals that compared two different approaches in navigating the machine's memory. I was captivated by the idea of what it meant to open the black box of memory: how would I build my own garbage collector and visualise it? What do memory leaks actually look like in real-time?

To transform this black box into a glass box, I realised that it wasn't completely absurd to just OWN the machine that executes the program: controlling the machine meant emulating the CPU and memory. Had I chosen arm64 or worse, the x86_64 architecture, I would be in for a very long journey. But I soon discovered a more recent architecture known as RISC-V, created in 2010. Not only does it avoid decades of legacy baggage, it also has a consistent encoding format and a minimal instruction set (about 40 instructions are enough to run a small compiled program). It's simple enough that a single person could take on this task of implementing a working RISC-V CPU emulator.

## The starting point: a compiled ELF executable

What I had always taken for granted until this point as a programmer was the ability to simply execute a compiled program. But from this point on, I am on my own. 

My source of truth for my emulator output is QEMU: it can already emulate many CPU architectures for real world usage, including RISC-V. So why not just use QEMU instead of building my own? QEMU is yet another black box: I can see its output, but have no control over the internal system. The goal of this project is to gain deeper understanding: I would emerge none the wiser with only QEMU.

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
Odin programmers will already notice that this looks nothing like typical Odin code. The reason is that my emulator program can't handle syscalls yet, so there's no operating system for the guest program to call on: everything is bare metal for now. Every procedure is marked as "c" to avoid Odin's context system, and I don't even have the luxury of printing to stdout: that also needs an operating system. And so I have to make do with the primitive UART address for getting characters on the screen.

```
@(export) :: keeps kmain visible to the linker.
UART      :: storing a byte at this address prints to the terminal.
SYSCON    :: storing 0x5555 here powers off the machine.
```

### Compile steps

Odin build command:

`odin build hellope.odin -file -target:freestanding_riscv64 -build-mode:obj -no-crt -no-entry-point -default-to-nil-allocator`

```
-target:freestanding_riscv64 :: RISC-V machine code with no OS assumed.
-no-crt -no-entry-point      :: No C runtime and no Odin startup code, both require an OS.
-default-to-nil-allocator    :: Odin's default allocators also expect an OS.
-build-mode:obj              :: Output an object file rather than an executable, which the linker will finish.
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

`llvm-mc -triple=riscv64 -filetype=obj boot.s -o boot.o`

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
Why use `0x80000000` as the RAM starting address? This matches QEMU's convention which I will follow.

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

It's time to replicate this result with my own CPU emulator...
