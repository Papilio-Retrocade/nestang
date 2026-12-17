with open('battlecity_prg.hex') as f:
    prg = [int(l.strip(), 16) for l in f if l.strip()]

# Search for STA abs $2001 = 8D 01 20
print('All STA $2001 (8D 01 20) write locations:')
for i in range(len(prg)-2):
    if prg[i]==0x8D and prg[i+1]==0x01 and prg[i+2]==0x20:
        cpu = 0xC000 + i
        # Show 4 bytes before
        pre = prg[max(0,i-4):i]
        print('  CPU 0x{:04X}: preceding bytes = {}'.format(cpu, ' '.join('{:02X}'.format(b) for b in pre)))

print()
print('All STA $2000 (8D 00 20) write locations:')
for i in range(len(prg)-2):
    if prg[i]==0x8D and prg[i+1]==0x00 and prg[i+2]==0x20:
        cpu = 0xC000 + i
        pre = prg[max(0,i-4):i]
        print('  CPU 0x{:04X}: preceding bytes = {}'.format(cpu, ' '.join('{:02X}'.format(b) for b in pre)))
