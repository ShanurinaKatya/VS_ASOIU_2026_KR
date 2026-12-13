; one clock = one microsecond; start on button, release, random delay, react
.text
start:
 LI R7, 0xF1
 LI R4, 0xFFFF
 LI R5, 0xFFFF
idle:
 LOAD R0, [R7]
 LI R1, 1
 AND R0,R0,R1
 CMPI R0,0
 BZ idle
release:
 LOAD R0,[R7]
 AND R0,R0,R1
 CMPI R0,0
 BNE release
 LI R6,0xF2
 LOAD R2,[R6]
 LI R3,255
 AND R2,R2,R3
 LI R3,50
 ADD R2,R2,R3
delay:
 WAIT 2000
 LOAD R0,[R7]
 AND R0,R0,R1
 CMPI R0,0
 BNE finish
 SUB R2,R2,R1
 CMPI R2,0
 BNE delay
 LI R6,0xF0
 STORE R1,[R6]
react:
 LOAD R0,[R7]
 LI R3,2
 AND R0,R0,R3
 CMPI R0,0
 BZ react
 HIGH_RES_TICK R2
 LI R6,0xF3
 LOAD R3,[R6]
 LI R6,0xF0
 LI R0,0
 STORE R0,[R6]
 ; unsigned lexicographic compare using sign-bit flip
 LI R6,0x8000
 XOR R0,R3,R6
 XOR R1,R5,R6
 CMP R0,R1
 BLT update
 BNE finish
 XOR R0,R2,R6
 XOR R1,R4,R6
 CMP R0,R1
 BGE finish
update:
 ; copy via OR with itself (R0 is not zero)
 OR R4,R2,R2
 OR R5,R3,R3
 LI R6,0xF4
 STORE R4,[R6]
 LI R6,0xF5
 STORE R5,[R6]
finish:
 LI R1,1
held:
 LOAD R0,[R7]
 AND R0,R0,R1
 CMPI R0,0
 BNE held
 JUMP idle
.data
.word 0
