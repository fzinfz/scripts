const fs = require('fs');
const path = require('path');

const DOCS_DIR = path.join(__dirname, '..');
const OUTPUT = path.join(__dirname, 'files.json');
const IGNORE_FILE = path.join(DOCS_DIR, 'ignore.txt');

function globToRegex(pattern) {
    return '^' + pattern
        .replace(/[.+^${}()|[\]\\]/g, '\\$&')
        .replace(/\*/g, '.*')
        .replace(/\?/g, '.') + '$';
}

function loadIgnorePatterns() {
    try {
        const text = fs.readFileSync(IGNORE_FILE, 'utf8');
        return text.split('\n')
            .map(p => p.trim())
            .filter(p => p && !p.startsWith('#'))
            .map(globToRegex);
    } catch (e) {
        return [];
    }
}

function globMatch(pattern, str) {
    return new RegExp(pattern).test(str);
}

function isIgnored(name, relativePath, patterns) {
    return patterns.some(p => globMatch(p, name) || globMatch(p, relativePath));
}

function buildTree(dir, relativePath = '', patterns) {
    const node = {
        name: path.basename(dir) || 'docs',
        type: 'tree',
        children: {}
    };

    const entries = fs.readdirSync(dir, { withFileTypes: true });
    for (const entry of entries) {
        const name = entry.name;
        const childRel = relativePath ? `${relativePath}/${name}` : name;

        if (name === 'cache' || name === 'files.json' || name === 'generate-files-json.js') continue;
        if (isIgnored(name, childRel, patterns)) continue;

        if (entry.isDirectory()) {
            const child = buildTree(path.join(dir, name), childRel, patterns);
            if (Object.keys(child.children).length > 0) {
                node.children[name] = child;
            }
        } else if (name.endsWith('.html') || name.endsWith('.htm')) {
            node.children[name] = {
                name: name,
                type: 'blob',
                path: childRel
            };
        }
    }

    return node;
}

const patterns = loadIgnorePatterns();
const tree = buildTree(DOCS_DIR, '', patterns);
fs.writeFileSync(OUTPUT, JSON.stringify(tree, null, 2) + '\n', 'utf8');
console.log(`Generated ${OUTPUT}`);
