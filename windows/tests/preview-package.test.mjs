import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = name => readFileSync(new URL("../" + name, import.meta.url));
const config = JSON.parse(read("src-tauri/tauri.conf.json"));

test("release version, desktop identity and installation channels agree", () => {
    const npm = JSON.parse(read("package.json"));
    const lock = JSON.parse(read("package-lock.json"));
    const cargo = file => read("src-tauri/" + file).toString()
        .match(/name = "kotoba-windows"\r?\nversion = "([^"]+)"/)?.[1];
    for (const version of [npm.version, lock.version, lock.packages[""].version,
        cargo("Cargo.toml"), cargo("Cargo.lock")]) {
        assert.equal(version, config.version);
    }
    assert.equal(config.productName, "Kotoba");
    assert.ok(read("src/app.html").toString().includes("<title>Kotoba</title>"));
    for (const file of ["src/lib/layout/AppShell.svelte", "src/lib/product/Settings.svelte", "src-tauri/Cargo.toml"]) {
        assert.doesNotMatch(read(file).toString(), /Kotoba Preview|预览版|发布候选版|\bW6\b/i);
    }
    assert.equal(config.app.windows[0].title, config.productName);
    assert.equal(config.identifier, "com.fumi.kotoba.windows.preview");
    assert.equal(config.bundle.windows.nsis.installMode, "currentUser");
    assert.equal(config.bundle.windows.wix.upgradeCode, "4AD86B9A-88B3-40DD-A7B9-2F1C75A9E1CB");
});

test("the window, NSIS installer and uninstaller use the same multi-size Windows icon", () => {
    const nsis = config.bundle.windows.nsis;
    assert.equal(nsis.installerIcon, nsis.uninstallerIcon);
    assert.ok(config.bundle.icon.includes(nsis.installerIcon));
    const ico = read("src-tauri/" + nsis.installerIcon);
    assert.equal(ico.readUInt16LE(2), 1);
    const sizes = new Set();
    for (let i = 0; i < ico.readUInt16LE(4); i++) {
        const at = 6 + i * 16;
        const width = ico[at] || 256;
        assert.equal(width, ico[at + 1] || 256);
        assert.ok(ico.readUInt32LE(at + 12) + ico.readUInt32LE(at + 8) <= ico.length);
        sizes.add(width);
    }
    for (const size of [16, 24, 32, 48, 64, 256]) assert.ok(sizes.has(size));
});

test("light and dark palettes stay outside green hues with readable text and controls", () => {
    const css = read("src/lib/styles/tokens.css").toString();
    const styles = css.split("@media (prefers-color-scheme: dark)");
    assert.equal(styles.length,2);
    for (const [i,style] of styles.entries()){
        const colors = Object.fromEntries([...style.matchAll(/--([a-z-]+):\s*#([0-9a-f]{6})/gi)].map(([,name,hex])=>[name,hex]));
        if(i===0)assert.equal(colors.background,'ffffff');
        const luminosity = hex => {
            const [r,g,b]=hex.match(/../g).map(c=>parseInt(c,16)/255);
            assert.ok(g<=Math.max(r,b), 'unexpected green tone #'+hex);
            const linear = n=>n<=.04045?n/12.92:((n+.055)/1.055)**2.4;
            return .2126*linear(r)+.7152*linear(g)+.0722*linear(b);
        };
        Object.values(colors).forEach(luminosity);
        for(const fg of ['accent','text-primary','text-secondary','danger']){
            for(const bg of ['background','surface','surface-secondary']){
                const [a,b]=[luminosity(colors[fg]),luminosity(colors[bg])].sort((a,b)=>b-a);
                assert.ok((a+.05)/(b+.05)>=4.5,fg+' on '+bg);
            }
        }
    }
});
