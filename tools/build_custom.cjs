// Builds custom/ : the Kill Team Studio teams that hold the Seal Of Approval, for
// the picker's "Custom" list. Studio is the source of truth for who has the seal.
//
//   node tools/build_custom.cjs render [n/m]   draw new or changed teams (part n of m)
//   node tools/build_custom.cjs upload [n/m]   put their pictures in Steam Cloud (TTS must be running)
//   node tools/build_custom.cjs write [URL]    write custom/index.json and custom/<id>.json
//
// Miniatures (custom/<id>-models.json) come from tools/build_custom_sets.py; "write" lists them.
//
// URL replaces Steam Cloud with a local server for a test. Drawings are kept in
// BUILD (outside the repository) and are reused while the team's version is the same.
const fs = require("node:fs"), path = require("node:path"), { createHash } = require("node:crypto"), { execFileSync } = require("node:child_process");
const SITE = "https://killteamcompanion.com";
const COMPANION = process.env.KT_COMPANION || "Y:/Ktcompanion/kt-companion";
const BUILD = process.env.KT_CUSTOM_BUILD || "Y:/Mods/custom-teams-build";
const CHROME = process.env.CHROME || "C:/Program Files/Google/Chrome/Application/chrome.exe";
const TTS = path.join(process.env.USERPROFILE || "", ".tts/tts.exe");
const OUT = path.join(__dirname, "../custom"), UPLOADS = path.join(BUILD, "uploads");
const sha = value => createHash("sha256").update(value).digest("hex");
const read = file => JSON.parse(fs.readFileSync(file, "utf8"));
const part = (list, spec) => { const [n, m] = (spec || "1/1").split("/").map(Number); return list.filter((_, i) => i % m === n - 1); };

async function get(url) {
  const response = await fetch(url, { signal: AbortSignal.timeout(60000) });
  if (!response.ok) throw Error(url + ": " + response.status);
  return response.json();
}
async function approvedTeams() {
  const teams = [];
  for (;;) {
    const page = await get(`${SITE}/api/studio/library?approved=true&offset=${teams.length}`);
    teams.push(...page.teams.filter(team => team.approval?.granted));
    if (!page.teams.length || teams.length >= page.total) return teams;
  }
}
const DRAWING = 2; // raise it to draw every team again
const stamp = team => `${DRAWING}|${team.version}|${team.updatedAt}`;
const folder = team => path.join(BUILD, team.id);
const drawn = team => fs.existsSync(path.join(folder(team), "pack.json")) && read(path.join(folder(team), "pack.json")).stamp === stamp(team);

// Runs inside the Studio page, with its own renderer. Operative cards lie on their
// side in Studio's atlas; here they get an atlas of their own, the right way up.
async function drawInPage(project) {
  const data = KTModel.validate(KTModel.migrate(project));
  const assets = await ktStudio.prepareTTS(data), files = {}, sheets = [], cards = [];
  // The site's content policy does not let a page fetch data: addresses.
  const blob = url => new Blob([Uint8Array.from(atob(url.slice(url.indexOf(",") + 1)), c => c.charCodeAt(0))], { type: url.slice(5, url.indexOf(";")) });
  const selection = new Set(data.selectionCards.map(card => card.id));
  // Fewer cards on an atlas are drawn larger, so the team is drawn in three goes.
  const GOES = [["selectionCards", "teamCards", "tokenCards"], ["strategicPloys", "firefightPloys", "equipment"], ["operatives"]];
  // The team is checked above; a third of it would not pass (four ploys are required).
  const validate = KTModel.validate, migrate = KTModel.migrate;
  KTModel.validate = KTModel.migrate = value => value;
  let tokens = [], dice = [], team;
  for (const [go, keys] of GOES.entries()) {
    const some = structuredClone(data);
    for (const key of GOES.flat()) if (!keys.includes(key)) some[key] = [];
    if (go && some.dice) some.dice.enabled = false;
    if (!keys.some(key => some[key].length) && !some.dice?.enabled) continue;
    const plan = KTTTS.plan(some, assets), pack = await KTTTS.browserPack(some, assets), bitmap = {};
    team = pack.team;
    if (!go) { tokens = pack.tokens; dice = pack.dice || []; }
    for (const item of pack.assets) {
      if (/^token-/.test(item.name) || item.name === "team-dice.png") files[item.name] = item.data;
      else bitmap[item.name] = await createImageBitmap(blob(item.data));
    }
    for (const [number, source] of pack.sheets.entries()) {
      const list = pack.cards.map((card, i) => ({ ...card, of: plan.cards[i] })).filter(card => card.sheet === number), landscape = list[0].landscape;
      const cell = bitmap[source.face].width / source.columns, tall = bitmap[source.face].height / source.rows;
      const w = landscape ? tall : cell, h = landscape ? cell : tall;
      let best;
      for (let columns = 1; columns <= 10; columns++) {
        const rows = Math.ceil(list.length / columns);
        if (rows > 7) continue;
        const scale = Math.min(1, 4096 / (columns * w), 4096 / (rows * h));
        if (!best || scale > best.scale || (scale === best.scale && columns * rows < best.columns * best.rows)) best = { columns, rows, scale };
      }
      const cw = Math.floor(w * best.scale), ch = Math.floor(h * best.scale), stem = `cards-${sheets.length + 1}`;
      for (const side of ["face", "back"]) {
        const canvas = document.createElement("canvas"); canvas.width = best.columns * cw; canvas.height = best.rows * ch;
        const context = canvas.getContext("2d", { alpha: false }); context.imageSmoothingQuality = "high";
        context.fillStyle = "#141718"; context.fillRect(0, 0, canvas.width, canvas.height);
        list.forEach((card, i) => {
          context.save(); context.translate((i % best.columns) * cw, Math.floor(i / best.columns) * ch);
          if (landscape) { context.translate(0, ch); context.rotate(-Math.PI / 2); }
          context.drawImage(bitmap[source[side]], (card.slot % source.columns) * cell, Math.floor(card.slot / source.columns) * tall, cell, tall, 0, 0, landscape ? ch : cw, landscape ? cw : ch);
          context.restore();
        });
        files[`${stem}-${side}.jpg`] = canvas.toDataURL("image/jpeg", 0.92);
      }
      list.forEach((card, i) => cards.push({ name: card.name, sheet: sheets.length, slot: i,
        group: card.of.groupId === "rules" && selection.has(card.of.sourceId) ? "selection" : card.of.groupId }));
      sheets.push({ columns: best.columns, rows: best.rows, face: `${stem}-face.jpg`, back: `${stem}-back.jpg` });
    }
  }
  Object.assign(KTModel, { validate, migrate });
  if (data.team.logo) {
    const picture = await createImageBitmap(blob(data.team.logo)), canvas = document.createElement("canvas");
    const scale = 160 / Math.max(picture.width, picture.height);
    canvas.width = canvas.height = 160;
    const w = picture.width * scale, h = picture.height * scale;
    canvas.getContext("2d").drawImage(picture, (160 - w) / 2, (160 - h) / 2, w, h);
    files["logo.png"] = canvas.toDataURL("image/png");
  }
  return { files, team, sheets, tokens, dice, cards };
}

async function render(spec) {
  const teams = part(await approvedTeams(), spec).filter(team => !drawn(team));
  if (!teams.length) return console.log("Every team is drawn already.");
  const { chromium } = require(process.env.PLAYWRIGHT || "playwright-core");
  const browser = await chromium.launch({ executablePath: CHROME });
  try {
    const page = await browser.newPage();
    await page.goto(SITE + "/studio", { waitUntil: "load" });
    await page.waitForFunction(() => window.ktStudio && window.KTTTS, null, { timeout: 60000 });
    for (const team of teams) {
      const started = Date.now(), { project } = await get(`${SITE}/api/studio/library/${team.id}`);
      const result = await page.evaluate(drawInPage, project), dir = folder(team);
      fs.rmSync(dir, { recursive: true, force: true }); fs.mkdirSync(dir, { recursive: true });
      const files = {};
      for (const [name, data] of Object.entries(result.files)) {
        const bytes = Buffer.from(data.slice(data.indexOf(",") + 1), "base64");
        // The hash in the name gives a changed picture a new address: TTS caches by address.
        files[name] = `KTCustom_${team.id.slice(0, 8)}_${name.replace(/\.\w+$/, "")}_${sha(bytes).slice(0, 10)}${path.extname(name)}`;
        fs.writeFileSync(path.join(dir, files[name]), bytes);
      }
      fs.writeFileSync(path.join(dir, "pack.json"), JSON.stringify({ ...result, files, stamp: stamp(team) }));
      console.log(`${team.name.trim()}: ${result.cards.length} cards, ${result.tokens.length} tokens, ${result.dice.length ? "dice" : "no dice"}, ${((Date.now() - started) / 1000).toFixed(1)} s`);
    }
  } finally { await browser.close(); }
}

const meshName = shape => `KTCustom_token_${shape}_v1.obj`;
function writeMeshes() {
  const { tokenMesh } = require(path.join(COMPANION, "src/domain/studio-tts-mesh.js")), dir = path.join(BUILD, "meshes");
  fs.mkdirSync(dir, { recursive: true });
  for (const shape of ["circle", "diamond", "octagon", "trapezoid"]) fs.writeFileSync(path.join(dir, meshName(shape)), tokenMesh(shape));
  return dir;
}
// One small file per upload, so several parts can run at once.
const uploaded = name => fs.existsSync(path.join(UPLOADS, name + ".url")) ? fs.readFileSync(path.join(UPLOADS, name + ".url"), "utf8") : null;
async function upload(spec) {
  const meshes = writeMeshes(), files = fs.readdirSync(meshes).map(name => path.join(meshes, name));
  for (const team of (await approvedTeams()).filter(drawn)) files.push(...Object.values(read(path.join(folder(team), "pack.json")).files).map(name => path.join(folder(team), name)));
  fs.mkdirSync(UPLOADS, { recursive: true });
  const waiting = part(files, spec).filter(file => !uploaded(path.basename(file)));
  for (const file of waiting) {
    const reply = JSON.parse(execFileSync(TTS, ["--json", "--timeout", "120", "cloud", "upload", "--path", path.resolve(file)], { encoding: "utf8" }));
    const url = JSON.stringify(reply.result || {}).match(/https?:\/\/[^"]+/)?.[0];
    if (!url) throw Error("No address for " + file + ": " + JSON.stringify(reply));
    fs.writeFileSync(path.join(UPLOADS, path.basename(file) + ".url"), url);
  }
  console.log(`${waiting.length} files uploaded.`);
}

const PLACES = { selection: "operative_selection", rules: "faction_rules", tokens: "token_guide", strategic: "strategy_ploys", firefight: "firefight_ploys", equipment: "equipment", operatives: "datacards" };
const TAGS = { operative_selection: "KTCardsOperativeSelection", faction_rules: "KTCardsFactionRule", token_guide: "KTCardsTokenGuide", strategy_ploys: "KTCardsStrategyPloy", firefight_ploys: "KTCardsFirefightPloy", equipment: "KTCardsEquipment", datacards: "KTCardsDatacard" };
const SLOTS = { strategy_ploys: 4, firefight_ploys: 4, faction_rules: 3 };
const TITLES = { operative_selection: "Operatives", faction_rules: "Faction Rules", token_guide: "Token Guide", strategy_ploys: "Strategy Ploys", firefight_ploys: "Firefight Ploys", equipment: "Equipment", datacards: "Datacards" };

function buildTeam(team, pack, link) {
  const { buildObject } = require(path.join(COMPANION, "src/domain/studio-tts-object.js"));
  const tag = "KTCustom_" + team.id, seed = parseInt(sha(team.id).slice(0, 6), 16);
  let count = 0;
  const guid = () => sha(team.id + ":" + count++).slice(0, 6);
  const object = (Name, Nickname, extra) => ({ GUID: guid(), Name, Nickname, Description: "", Transform: { posX: 0, posY: 0, posZ: 0, rotX: 0, rotY: 180, rotZ: 0, scaleX: 1, scaleY: 1, scaleZ: 1 },
    ColorDiffuse: { r: 0.713235259, g: 0.713235259, b: 0.713235259 }, Grid: true, Snap: true, Autoraise: true, Sticky: true, Tooltip: true, Hands: true, HideWhenFaceDown: true, SidewaysCard: false, LuaScript: "", LuaScriptState: "", XmlUI: "", ...extra });
  const keys = pack.sheets.map((_, i) => 1000000 + (seed * 4 + i) % 9000000);
  const sheet = i => ({ FaceURL: link(pack.files[pack.sheets[i].face]), BackURL: link(pack.files[pack.sheets[i].back]), NumWidth: pack.sheets[i].columns, NumHeight: pack.sheets[i].rows, BackIsHidden: true, UniqueBack: true, Type: 0 });
  const card = (item, place) => object("Card", item.name.replace(/^Пустое место \d+/, TITLES[place]), { Tags: [tag, TAGS[place]], CardID: keys[item.sheet] * 100 + item.slot, CustomDeck: { [keys[item.sheet]]: sheet(item.sheet) } });
  const pieces = [];
  for (const [group, place] of Object.entries(PLACES)) {
    const slots = Array.from({ length: SLOTS[place] || 1 }, () => []);
    pack.cards.filter(item => item.group === group).forEach((item, i) => slots[place === "faction_rules" ? Math.min(i, 2) : i % slots.length].push(card(item, place)));
    slots.forEach((cards, i) => {
      if (!cards.length) return;
      cards.reverse(); // the last card of a deck lies on top
      pieces.push({ place, slot: i + 1, object: cards.length === 1 ? cards[0] : object("Deck", TITLES[place], { Tags: [tag, TAGS[place]], DeckIDs: cards.map(item => item.CardID), CustomDeck: Object.assign({}, ...cards.map(item => item.CustomDeck)), ContainedObjects: cards }) });
    });
  }
  // Tokens and dice are exactly those of a Studio export, with cloud addresses.
  const shapes = Object.fromEntries(pack.tokens.map(token => [token.image, token.shape || "circle"]));
  const bag = buildObject({ team: pack.team, sheets: [], cards: [], tokens: pack.tokens, dice: pack.dice }, "asset:");
  const fix = value => {
    if (Array.isArray(value)) return value.map(fix);
    if (value && typeof value === "object") {
      const copy = Object.fromEntries(Object.entries(value).map(([key, inner]) => [key, fix(inner)]));
      if (copy.GUID) { copy.GUID = guid(); copy.Tags = [...(copy.Tags || []), tag]; }
      return copy;
    }
    if (typeof value !== "string" || !value.startsWith("asset:")) return value;
    const name = value.slice(6);
    return link(name.endsWith(".obj") ? meshName(shapes[name.replace(/obj$/, "png")]) : pack.files[name]);
  };
  const extras = bag.ContainedObjects.map(fix), tokens = extras.find(item => item.Tags.includes("KTCardsTokenBag")), die = extras.find(item => item.Name === "Custom_Dice");
  if (tokens) pieces.push({ place: "token_bag", slot: 1, object: tokens });
  if (die) pieces.push({ place: "dice_team", slot: 1, object: { ...die, Tags: [...die.Tags, "KTDice_Team"] } });
  return { schema: 1, id: team.id, name: team.name.trim(), pieces: pieces.map(({ object: item, ...rest }) => ({ ...rest, json: JSON.stringify(item) })) };
}

async function write(base) {
  const link = name => {
    const url = !name ? null : base ? `${base.replace(/\/$/, "")}/${name}` : uploaded(name);
    if (!url) throw Error("Not uploaded yet: " + name);
    return url;
  };
  writeMeshes();
  const teams = await approvedTeams(), late = teams.filter(team => !drawn(team));
  if (late.length) throw Error("Draw first: " + late.map(team => team.name).join(", "));
  fs.mkdirSync(OUT, { recursive: true });
  const list = teams.map(team => {
    const pack = read(path.join(folder(team), "pack.json")), text = JSON.stringify(buildTeam(team, pack, link)), file = `custom/${team.id}.json`;
    if (text.includes("asset:")) throw Error("An address was not replaced: " + team.name);
    fs.writeFileSync(path.join(__dirname, "..", file), text + "\n");
    const miniatures = path.join(OUT, team.id + "-models.json"), sets = fs.existsSync(miniatures) && fs.readFileSync(miniatures, "utf8");
    const models = sets ? { file: `custom/${team.id}-models.json`, hash: sha(sets).slice(0, 12), count: JSON.parse(sets).sets.reduce((sum, set) => sum + set.models.length, 0) } : undefined;
    return { id: team.id, name: team.name.trim(), version: team.version || "", models, logo: pack.files["logo.png"] ? link(pack.files["logo.png"]) : null, file, hash: sha(text).slice(0, 12) };
  }).sort((a, b) => a.name.toLowerCase() < b.name.toLowerCase() ? -1 : 1);
  const keep = new Set(["index.json", ...list.flatMap(team => [team.id + ".json", team.id + "-models.json"])]);
  for (const name of fs.readdirSync(OUT)) if (/^[0-9a-f-]{36}(-models)?\.json$/.test(name) && !keep.has(name)) fs.unlinkSync(path.join(OUT, name)); // the seal was revoked
  fs.writeFileSync(path.join(OUT, "index.json"), JSON.stringify({ schema: 1, teams: list }, null, 1) + "\n");
  console.log(`${list.length} teams written.`);
}

const [command, argument] = process.argv.slice(2), run = { render, upload, write }[command];
if (!run) { console.error("Use render, upload or write."); process.exit(2); }
run(argument).catch(error => { console.error(error); process.exit(1); });
