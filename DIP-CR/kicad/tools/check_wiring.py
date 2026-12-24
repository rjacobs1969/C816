#!/usr/bin/env python3
"""Compares the schematic with both pin files and with the datasheets of the chips.

    ./check_wiring.py              reads ../DIP-CR.kicad_sch, needs kicad-cli
    ./check_wiring.py FILE.xml     reads a netlist (kicad-cli sch export netlist --format kicadxml)

Run it after every change of the schematic or of a .cst file. It prints each difference and
ends with "errors: 0" if there is none. The tables below are typed over from the Sipeed
schematics and the datasheets, on purpose not taken from the drawing. If you change the
design, change them too.
"""
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
SCHEMATIC = os.path.join(HERE, '..', 'DIP-CR.kicad_sch')
PIN_FILES = os.path.join(HERE, '..', '..')

# ---- Headers of the Nanos: FPGA pin at position 1, 2, 3, ... ----
HEADERS = {
    'A1': {  # Tang Nano 9K, Sipeed schematic v3674
        'J5': [38, 37, 36, 39, 25, 26, 27, 28, 29, 30, 33, 34, 40, 35, 41, 42, 51, 53, 54, 55, 56, 57, 68, 69],
        'J6': [63, 86, 85, 84, 83, 82, 81, 80, 79, 77, 76, 75, 74, 73, 72, 71, 70, '5V', 48, 49, 31, 32, 'GND', '3V3'],
    },
    'A2': {  # Tang Nano 20K, Sipeed schematic v3923
        'J6': [73, 74, 75, 85, 77, 15, 16, 27, 28, 25, 26, 29, 30, 31, 17, 20, 19, 18, '3V3', 'GND'],
        'J5': ['5V', 'GND', 76, 80, 42, 41, 56, 54, 51, 48, 55, 49, 86, 79, 'GND', '3V3', 72, 71, 53, 52],
    },
}
NANOS = {'A1': 'nano9k_system.cst', 'A2': 'nano20k_av.cst'}

# ---- Signal in the pin file -> line in the schematic. # is the index ----
SIGNALS = {
    'cpu_d': 'D#', 'ram_a': 'RAM_A#', 'ram_ce_n': 'RAM#_CE', 'mux_hi_oe_n': 'MUX_HI_OE', 'mux_lo_oe_n': 'MUX_LO_OE',
    'cpu_rwb': 'R/W', 'cpu_phi2': 'PHI2', 'cpu_vda': 'VDA', 'cpu_irq_n': 'IRQ', 'cpu_res_n': 'RES', 'ram_oe_n': 'RAM_OE',
    'cpu_nmi_n': 'NMI', 'cpu_vp_n': 'VP', 'av_cs_n': 'AV_CS', 'via_cs_n': 'VIA_CS', 'via_phi2': 'VIA_PHI2', 'usb_dp': 'USB_D+',
    'usb_dm': 'USB_D-',
}
MUX = {'A1': 'MUX_A#', 'A2': 'VMUX_A#'}


# ---- Chips: line at every connected pin. The other pins must be open ----
def bus(first_pin, name, count, first=0, step=1):
    return {first_pin + step * i: f'{name}{first + i}' for i in range(count)}


def converter(supply, enable, first, mux):
    return {1: supply, 20: supply, 10: 'GND', 19: enable, **bus(2, 'A', 8, first), **bus(18, mux, 8, step=-1)}


SRAM = dict(enumerate((
    'RAM_A18 RAM_A16 RAM_A14 A12 A7 A6 A5 A4 A3 A2 A1 A0 D0 D1 D2 GND '
    'D3 D4 D5 D6 D7 CE A10 RAM_OE A11 A9 A8 RAM_A13 R/W RAM_A17 RAM_A15 +3V3').split(), 1))
CHIPS = {
    'U1': {1: 'VP', 2: 'RDY', 3: 'ABORT', 4: 'IRQ', 6: 'NMI', 8: '+3V3', 21: 'GND', 34: 'R/W', 36: 'BE', 37: 'PHI2', 39: 'VDA',
           40: 'RES', **bus(9, 'A', 12), **bus(22, 'A', 4, 12), **bus(33, 'D', 8, step=-1)},
    'U2': converter('+1V8', 'MUX_HI_OE', 8, 'MUX_A'),
    'U3': converter('+1V8', 'MUX_LO_OE', 0, 'MUX_A'),
    'U4': {**SRAM, 22: 'RAM0_CE'},
    'U5': {**SRAM, 22: 'RAM1_CE'},
    'U6': {1: 'GND', 20: '+3V3', 18: 'CB1', 19: 'CB2', 21: 'VIA_IRQ', 22: 'R/W', 23: 'VIA_CS', 24: '+3V3',
           25: 'VIA_PHI2', 34: 'RES', 39: 'CA2', 40: 'CA1', **bus(2, 'PA', 8), **bus(10, 'PB', 8),
           **bus(33, 'D', 8, step=-1), **bus(38, 'A', 4, step=-1)},
    'U7': {1: 'GND', 2: '+3V3', 3: '+1V8'},
    'U8': converter('+3V3', 'MUX_HI_OE', 8, 'VMUX_A'),
    'U9': converter('+3V3', 'MUX_LO_OE', 0, 'VMUX_A'),
    'D1': {1: 'VIA_IRQ', 2: 'IRQ'},     # 1 = cathode
    'C7': {1: '+3V3', 2: 'GND'},        # 1 = plus
    'C8': {1: '+5V', 2: 'GND'},
}
# Parts where the direction does not matter
PARTS = {
    'R1': ('MUX_HI_OE', '+3V3'), 'R2': ('MUX_LO_OE', '+3V3'), 'R3': ('AV_CS', '+3V3'), 'R4': ('VIA_CS', '+3V3'),
    'R5': ('RES', 'GND'), 'R6': ('IRQ', '+3V3'), 'R7': ('NMI', '+3V3'), 'R8': ('ABORT', '+3V3'), 'R9': ('RDY', '+3V3'),
    'R10': ('BE', '+3V3'), 'C1': ('+3V3', 'GND'), 'C2': ('+1V8', 'GND'), 'C3': ('+1V8', 'GND'), 'C4': ('+3V3', 'GND'),
    'C5': ('+3V3', 'GND'), 'C6': ('+3V3', 'GND'), 'C9': ('+3V3', 'GND'), 'C10': ('+1V8', 'GND'), 'C11': ('+3V3', 'GND'),
    'C12': ('+3V3', 'GND'), 'JP1': ('+5V_9K', '+5V'),
}
# Supply pins of the Nanos, and the USB socket. None = must be open
SINGLE = {
    ('A1', 'J6.24'): '+3V3', ('A1', 'J6.23'): 'GND', ('A1', 'J6.18'): '+5V_9K',
    ('A2', 'J5.1'): '+5V', ('A2', 'J5.2'): 'GND', ('A2', 'J5.15'): 'GND', ('A2', 'J6.20'): 'GND',
    ('A2', 'J6.19'): None, ('A2', 'J5.16'): None,
    ('J2', '1'): '+5V', ('J2', '4'): 'GND', ('J2', 'SH'): 'GND',
}
# USB data: socket pin, series resistor, resistor to ground, line to the 20K
USB = [('3', 'R11', 'R13', 'USB_D+'), ('2', 'R12', 'R14', 'USB_D-')]

errors = 0


def wrong(*what):
    global errors
    errors += 1
    print('WRONG', *what)


def read_netlist():
    if len(sys.argv) > 1:
        return ET.parse(sys.argv[1])
    with tempfile.TemporaryDirectory() as folder:
        file = os.path.join(folder, 'net.xml')
        try:
            run = subprocess.run(['kicad-cli', 'sch', 'export', 'netlist', '--format', 'kicadxml', '-o', file, SCHEMATIC],
                                 capture_output=True, text=True)
        except FileNotFoundError:
            sys.exit('kicad-cli not found: install KiCad 10, or give a netlist')
        if not os.path.exists(file):
            sys.exit('kicad-cli made no netlist:\n' + run.stdout + run.stderr)
        return ET.parse(file)


netlist = read_netlist()
lines = {}      # (part, pin) -> line; '' = open
members = {}    # line -> set of (part, pin)
for item in netlist.iter('net'):
    name = item.get('name').lstrip('/').replace('~{', '').replace('}', '').upper()
    if name.startswith('UNCONNECTED'):
        name = ''
    for node in item.iter('node'):
        key = (node.get('ref'), node.get('pin'))
        lines[key] = name
        if name:
            members.setdefault(name, set()).add(key)


def expect(part, pin, want):
    found = lines.get((part, str(pin)))
    if found != (want or ''):
        wrong(part, 'pin', pin, 'should be', want or 'open', 'but is', 'missing' if found is None else found or 'open')


# ---- The Nanos against their pin files ----
for part, file in NANOS.items():
    where = {v: f'{h}.{i}' for h, pins in HEADERS[part].items() for i, v in enumerate(pins, 1) if isinstance(v, int)}
    text = open(os.path.join(PIN_FILES, file)).read()
    used, checked = set(), 0
    for m in re.finditer(r'^IO_LOC\s+"(\w+)(?:\[(\d+)\])?"\s+([\d,]+);[ \t]*(?://\s*(J\d\.\d+))?', text, re.M):
        signal, index, pins, comment = m[1], m[2] or '', [int(p) for p in m[3].split(',')], m[4]
        want = MUX[part] if signal == 'mux_a' else SIGNALS.get(signal)
        if want is None:                # HDMI, LEDs and so on: nothing may be connected to it
            for p in pins:
                if p in where:
                    expect(part, where[p], None)
            continue
        if pins[0] not in where:
            wrong(file, signal + index, 'pin', pins[0], 'is not on a header')
            continue
        spot = where[pins[0]]
        used.add(spot)
        checked += 1
        if comment and comment != spot:
            wrong(file, signal + index, 'the comment says', comment, 'but pin', pins[0], 'is', spot)
        expect(part, spot, want.replace('#', index))
    for spot in where.values():
        if spot not in used and lines.get((part, spot)):
            wrong(part, spot, 'is connected to', lines[(part, spot)], 'but not in', file)
    print(f'{file}: {checked} signals checked')
    # The pin names in the symbol
    symbol = next(c.find('libsource').get('part') for c in netlist.iter('comp') if c.get('ref') == part)
    names = {p.get('num'): p.get('name') for lib in netlist.iter('libpart') if lib.get('part') == symbol for p in lib.iter('pin')}
    for header, pins in HEADERS[part].items():
        for i, v in enumerate(pins, 1):
            if names.get(f'{header}.{i}') != str(v):
                wrong(f'symbol {symbol}: {header}.{i} should be', v, 'but is', names.get(f'{header}.{i}'))

# ---- Everything else ----
for part, pins in CHIPS.items():
    for pin, want in pins.items():
        expect(part, pin, want)
    for (p, pin), line in lines.items():
        if p == part and line and not (pin.isdigit() and int(pin) in pins):
            wrong(part, 'pin', pin, 'should be open but is', line)
for part, want in PARTS.items():
    found = {lines.get((part, '1')), lines.get((part, '2'))}
    if found != set(want):
        wrong(part, 'should be between', *want, 'but is between', *map(str, found))
for (part, pin), want in SINGLE.items():
    expect(part, pin, want)
for pin, series, ground, line in USB:
    middle = lines.get(('J2', pin)) or '?'
    if {p for p, _ in members.get(middle, ())} != {'J2', series, ground}:
        wrong('USB socket pin', pin, 'should go to', series, 'and', ground, 'only')
    for part, want in ((series, line), (ground, 'GND')):
        if {lines.get((part, '1')), lines.get((part, '2'))} != {middle, want}:
            wrong(part, 'should be between the USB socket and', want)

print(f'parts: {len(list(netlist.iter("comp")))}  lines: {len(members)}  errors: {errors}')
sys.exit(errors > 0)
