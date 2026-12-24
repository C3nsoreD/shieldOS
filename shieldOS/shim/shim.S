/* SPDX-License-Identifier: GPL-2.0+ */
/*
 * Entry shim: makes NVIDIA's bootloader start U-Boot as if it were a kernel.
 *
 * The vendor bootloader ignores the load address in the boot.img header and
 * jumps to wherever it put the image (DRAM + 0x80000 on the 5.2.0 firmware),
 * while U-Boot must run from CONFIG_TEXT_BASE. This code runs from any
 * address, puts the CPU into a known state, copies the payload that follows
 * it to TEXT_BASE and jumps there.
 *
 * Retail tablets have no serial port, so progress is drawn as bars at the top
 * of the framebuffer that the vendor bootloader leaves on:
 *   white  the shim is running
 *   green  U-Boot was copied and verified, jumping to it
 *   red    the copy does not match (stops here)
 */

#define HANDOFF_MAGIC	0x44494853	/* "SHID" */
#define FB_BASE		0xad012000
#define FB_STRIDE	(1216 * 4)
#define BAR_LINES	64

	.syntax	unified
	.arch	armv7-a
	.arm
	.section .text
	.globl	_start
_start:
	/* Linux zImage header, for tools that look for it */
	.rept	8
	nop
	.endr
	b	entry
	.word	0x016f2818
	.word	0
	.word	_end - _start

entry:
	mov	r12, r2			@ vendor DTB or ATAGs, kept for U-Boot
	/* SVC mode (unless in HYP), interrupts and aborts masked */
	mrs	r0, cpsr
	and	r1, r0, #0x1f
	teq	r1, #0x1a
	bicne	r0, r0, #0x1f
	orrne	r0, r0, #0x13
	orr	r0, r0, #0x1c0
	msr	cpsr_cxsf, r0

	/* Data cache and MMU off; flush first in case they were on */
	mrc	p15, 0, r0, c1, c0, 0
	tst	r0, #(1 << 2)
	blne	flush_dcache
	mrc	p15, 0, r0, c1, c0, 0
	bic	r0, r0, #(1 << 2)	@ C
	bic	r0, r0, #(1 << 0)	@ M
	orr	r0, r0, #(1 << 12)	@ I: U-Boot expects it to be on
	mcr	p15, 0, r0, c1, c0, 0
	isb
	bl	flush_dcache		@ lines allocated while flushing
	mov	r0, #0
	mcr	p15, 0, r0, c8, c7, 0	@ TLBs
	mcr	p15, 0, r0, c7, c5, 0	@ I-cache
	mcr	p15, 0, r0, c7, c5, 6	@ branch predictor
	dsb
	isb

	mov	r0, #0
	mvn	r1, #0
	bl	bar

	/* Copy the payload. TEXT_BASE is far above any known load address */
	adr	r4, payload_info
	ldmia	r4, {r5, r6, r7}	@ offset, size, TEXT_BASE
	add	r5, r5, r4
	mov	r0, r5
	mov	r1, r7
	add	r2, r5, r6
1:	ldmia	r0!, {r3, r8-r10}
	stmia	r1!, {r3, r8-r10}
	cmp	r0, r2
	blo	1b
	dsb

	mov	r0, r5
	mov	r1, r7
2:	ldr	r3, [r0], #4
	ldr	r8, [r1], #4
	cmp	r3, r8
	bne	bad_copy
	cmp	r0, r2
	blo	2b

	mov	r0, #1
	ldr	r1, =0xff00ff00
	bl	bar

	mov	r0, #0
	mcr	p15, 0, r0, c7, c5, 0
	mcr	p15, 0, r0, c7, c5, 6
	dsb
	isb
	/* Read back by board/nvidia/shieldtablet/shieldtablet.c */
	ldr	r0, =HANDOFF_MAGIC
	str	r0, [r7, #-8]
	str	r12, [r7, #-4]
	dsb
	mov	r0, #0
	mov	r1, #0
	mov	r2, #0
	mov	r3, #0
	bx	r7

bad_copy:
	mov	r0, #1
	ldr	r1, =0xff0000ff
	bl	bar
3:	wfi
	b	3b

/* bar(index, colour): clobbers r0-r3 */
bar:
	ldr	r2, =(FB_STRIDE * BAR_LINES)
	mul	r0, r0, r2
	ldr	r3, =FB_BASE
	add	r0, r0, r3
	add	r2, r2, r0
4:	str	r1, [r0], #4
	cmp	r0, r2
	blo	4b
	dsb
	bx	lr

/* Clean and invalidate all data caches by set/way (ARM ARM B2.2.7) */
flush_dcache:
	dmb
	mrc	p15, 1, r0, c0, c0, 1	@ CLIDR
	ands	r3, r0, #0x7000000
	mov	r3, r3, lsr #23		@ level of coherency * 2
	beq	9f
	mov	r10, #0
5:	add	r2, r10, r10, lsr #1
	mov	r1, r0, lsr r2
	and	r1, r1, #7
	cmp	r1, #2
	blt	8f
	mcr	p15, 2, r10, c0, c0, 0	@ CSSELR
	isb
	mrc	p15, 1, r1, c0, c0, 0	@ CCSIDR
	and	r2, r1, #7
	add	r2, r2, #4		@ log2(line size)
	ldr	r4, =0x3ff
	ands	r4, r4, r1, lsr #3	@ ways - 1
	clz	r5, r4
	ldr	r7, =0x7fff
	ands	r7, r7, r1, lsr #13	@ sets - 1
6:	mov	r9, r4
7:	orr	r11, r10, r9, lsl r5
	orr	r11, r11, r7, lsl r2
	mcr	p15, 0, r11, c7, c14, 2	@ DCCISW
	subs	r9, r9, #1
	bge	7b
	subs	r7, r7, #1
	bge	6b
8:	add	r10, r10, #2
	cmp	r3, r10
	bgt	5b
9:	mov	r10, #0
	mcr	p15, 2, r10, c0, c0, 0
	dsb
	isb
	bx	lr

	.ltorg
	.align	2
payload_info:
	.word	payload - payload_info
	.word	payload_end - payload
	.word	TEXT_BASE

	.align	4
payload:
	.incbin	PAYLOAD
	.align	4
payload_end:
_end:
