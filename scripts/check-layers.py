#!/usr/bin/env python3
"""Check the module layering: a module may import only from its own layer or the layers below it, and the manifest's
dependency list for every target matches what its sources import.

    Core <- Services
    Core <- Design
    Core, Services, Design <- Features <- App
"""
import glob, os, re, sys

ALLOWED = {
    'Core': {'Core'},
    'Services': {'Core', 'Services'},
    'Design': {'Core', 'Design'},
    'Features': {'Core', 'Services', 'Design', 'Features'},
    'App': {'Core', 'Services', 'Design', 'Features', 'App'},
}
IMPORT = re.compile(r'^\s*(?:@testable\s+|@preconcurrency\s+|public\s+)*import\s+(?:(?:struct|class|enum|protocol|func|var|typealias)\s+)?([A-Za-z_][A-Za-z0-9_]*)', re.M)

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
os.chdir(root)
layer_of, folder = {}, {}
for layer in ALLOWED:
    for path in sorted(glob.glob(f'Sources/{layer}/*/')):
        name = os.path.basename(path.rstrip('/'))
        layer_of[name], folder[name] = layer, path
for path in sorted(glob.glob('Tests/*/')):
    folder[os.path.basename(path.rstrip('/'))] = path

manifest = open('Package.swift').read()
declared = {name: set(re.findall(r'"([^"]+)"', deps))
            for name, deps in re.findall(r'\.(?:target|testTarget|executableTarget)\(name: "([^"]+)", dependencies: \[([^\]]*)\]', manifest)}

problems = []
for name, path in folder.items():
    imported = set()
    for source in glob.glob(path + '**/*.swift', recursive=True):
        imported.update(IMPORT.findall(open(source).read()))
    imported = (imported & set(folder)) - {name}
    if name in layer_of:
        for other in sorted(imported):
            if layer_of[other] not in ALLOWED[layer_of[name]]:
                problems.append(f'{name} ({layer_of[name]}) may not import {other} ({layer_of[other]})')
    if name not in declared:
        problems.append(f'{name} has a folder but no target in Package.swift')
    elif declared[name] != imported:
        extra, missing = sorted(declared[name] - imported), sorted(imported - declared[name])
        problems.append(f'{name}: manifest and imports differ (listed but not imported: {extra}; imported but not listed: {missing})')
for name in declared:
    if name not in folder:
        problems.append(f'{name} is in Package.swift but has no folder')

if problems:
    print('\n'.join(problems))
    sys.exit(1)
print(f'{len(layer_of)} modules in {len(ALLOWED)} layers and {len(folder) - len(layer_of)} test targets: layering holds')
