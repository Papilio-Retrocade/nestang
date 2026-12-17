with open('battlecity_prg.hex') as f:
    prg = [int(l.strip(), 16) for l in f if l.strip()]

op_info = {
    0x00:('BRK',1), 0x01:('ORA (zp,x)',2), 0x05:('ORA zp',2), 0x06:('ASL zp',2),
    0x08:('PHP',1), 0x09:('ORA #',2), 0x0A:('ASL',1), 0x0D:('ORA abs',3),
    0x10:('BPL rel',2), 0x11:('ORA (zp),y',2), 0x18:('CLC',1), 0x20:('JSR abs',3),
    0x24:('BIT zp',2), 0x25:('AND zp',2), 0x28:('PLP',1), 0x29:('AND #',2),
    0x2C:('BIT abs',3), 0x30:('BMI rel',2), 0x38:('SEC',1), 0x40:('RTI',1),
    0x48:('PHA',1), 0x49:('EOR #',2), 0x4A:('LSR',1), 0x4C:('JMP abs',3),
    0x60:('RTS',1), 0x65:('ADC zp',2), 0x68:('PLA',1), 0x69:('ADC #',2),
    0x6C:('JMP (ind)',3), 0x6D:('ADC abs',3), 0x78:('SEI',1), 0x79:('ADC abs,y',3),
    0x7D:('ADC abs,x',3), 0x81:('STA (zp,x)',2), 0x84:('STY zp',2), 0x85:('STA zp',2),
    0x86:('STX zp',2), 0x88:('DEY',1), 0x8A:('TXA',1), 0x8C:('STY abs',3),
    0x8D:('STA abs',3), 0x8E:('STX abs',3), 0x90:('BCC rel',2), 0x91:('STA (zp),y',2),
    0x94:('STY zp,x',2), 0x95:('STA zp,x',2), 0x98:('TYA',1), 0x99:('STA abs,y',3),
    0x9A:('TXS',1), 0x9D:('STA abs,x',3), 0xA0:('LDY #',2), 0xA1:('LDA (zp,x)',2),
    0xA2:('LDX #',2), 0xA4:('LDY zp',2), 0xA5:('LDA zp',2), 0xA6:('LDX zp',2),
    0xA8:('TAY',1), 0xA9:('LDA #',2), 0xAA:('TAX',1), 0xAC:('LDY abs',3),
    0xAD:('LDA abs',3), 0xAE:('LDX abs',3), 0xB0:('BCS rel',2), 0xB1:('LDA (zp),y',2),
    0xB4:('LDY zp,x',2), 0xB5:('LDA zp,x',2), 0xB9:('LDA abs,y',3), 0xBD:('LDA abs,x',3),
    0xC0:('CPY #',2), 0xC4:('CPY zp',2), 0xC5:('CMP zp',2), 0xC8:('INY',1),
    0xC9:('CMP #',2), 0xCA:('DEX',1), 0xCC:('CPY abs',3), 0xCD:('CMP abs',3),
    0xD0:('BNE rel',2), 0xD5:('CMP zp,x',2), 0xD8:('CLD',1), 0xE0:('CPX #',2),
    0xE4:('CPX zp',2), 0xE5:('SBC zp',2), 0xE6:('INC zp',2), 0xE8:('INX',1),
    0xE9:('SBC #',2), 0xEA:('NOP',1), 0xED:('SBC abs',3), 0xEE:('INC abs',3),
    0xF0:('BEQ rel',2), 0xF5:('SBC zp,x',2), 0xF6:('INC zp,x',2), 0xF8:('SED',1),
    0xF9:('SBC abs,y',3),
}

PPU_ADDRS = {0x2000:'PPUCTRL',0x2001:'PPUMASK',0x2002:'PPUSTATUS',
             0x2003:'OAMADDR',0x2004:'OAMDATA',0x2005:'PPUSCROLL',
             0x2006:'PPUADDR',0x2007:'PPUDATA',0x4014:'OAMDMA'}

def dis(offset, count=80, label=''):
    print(f'=== {label} (PRG offset=0x{offset:04X}, CPU=${0xC000+offset:04X}) ===')
    i = offset
    shown = 0
    while shown < count and i < len(prg):
        b = prg[i]
        mn, l = op_info.get(b, ('??? 0x{:02X}'.format(b), 1))
        args = prg[i+1:i+l]
        if l==2: astr = '{:02X}'.format(args[0]) if args else ''
        elif l==3: astr = '{:02X} {:02X}'.format(args[0], args[1]) if len(args)==2 else ''
        else: astr = ''
        extra = ''
        if 'STA abs' in mn and l==3 and len(args)==2:
            addr = args[0] | (args[1] << 8)
            nm = PPU_ADDRS.get(addr,'')
            if nm: extra = '  ; -> ' + nm
        if 'LDA abs' in mn and l==3 and len(args)==2:
            addr = args[0] | (args[1] << 8)
            nm = PPU_ADDRS.get(addr,'')
            if nm: extra = '  ; <- read ' + nm
        if 'LDA #' == mn and l==2 and args:
            extra = '  ; imm=0x{:02X}={}'.format(args[0], args[0])
        cpu = 0xC000 + i
        print('  {:04X}: {:02X} {:<6} {}{}'.format(cpu, b, astr, mn, extra))
        if mn in ('RTS', 'RTI', 'BRK'):
            break
        i += l; shown += 1

# $D689 subroutine
dis(0x1689, 80, 'D689 subroutine')
