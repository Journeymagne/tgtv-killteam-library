// Keeps custom/ up to date: the Kill Team Studio teams that hold the Seal Of Approval,
// for the picker's "Custom" list. Studio is the source of truth for who has the seal.
//
//   node tools/build_custom.cjs [folder for new pictures]
//
// Only teams that changed in Studio since the last run (`stamp` in custom/index.json)
// are drawn again, with Studio's own renderer; their miniatures are rebuilt too, as are
// those whose set in tools/custom_sets changed. A team that fails keeps its published
// version and is tried again on the next run. .github/workflows/studio-cards.yml runs
// this every hour and pushes the new pictures to the branch PICTURES, custom/ to main.
const fs = require("node:fs"), os = require("node:os"), path = require("node:path"), { createHash } = require("node:crypto"), { execFileSync } = require("node:child_process");
const SITE = "https://killteamcompanion.com";
const COMPANION = process.env.KT_COMPANION || "Y:/Ktcompanion/kt-companion"; // Journeymagne/tgtv-tournament-system
const CHROME = process.env.CHROME || "C:/Program Files/Google/Chrome/Application/chrome.exe";
const PICTURES = `https://raw.githubusercontent.com/Journeymagne/tgtv-killteam-library/${process.env.PICTURES || "pictures"}/`;
const ROOT = path.join(__dirname, ".."), OUT = path.join(ROOT, "custom"), INDEX = path.join(OUT, "index.json");
const FAILED = path.join(__dirname, "custom_failed.json"); // teams whose failure has been reported
const MESHES = require("./custom_meshes.json"); // token shapes in Steam Cloud, made by the site's studio-tts-mesh.js
const DRAWING = 2; // raise it to draw every team again
const MINIATURES = 1; // raise it to build every set again
const sha = value => createHash("sha256").update(value).digest("hex");
const read = file => JSON.parse(fs.readFileSync(file, "utf8"));

async function get(url) {
  for (let attempt = 1; ; attempt++) {
    try {
      const response = await fetch(url, { signal: AbortSignal.timeout(60000) });
      if (!response.ok) throw Error(url + ": " + response.status);
      return await response.json();
    } catch (error) {
      if (attempt === 3) throw error;
      await new Promise(done => setTimeout(done, attempt * 10000));
    }
  }
}
async function approvedTeams() {
  const teams = [];
  for (;;) {
    const page = await get(`${SITE}/api/studio/library?approved=true&offset=${teams.length}`);
    teams.push(...page.teams.filter(team => team.approval?.granted));
    if (!page.teams.length || teams.length >= page.total) return teams;
  }
}
const stamp = team => `${DRAWING}|${team.version}|${team.updatedAt}`;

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

async function draw(browser, team, pictures) {
  const { project } = await get(`${SITE}/api/studio/library/${team.id}`), page = await browser.newPage();
  try {
    await page.goto(SITE + "/studio", { waitUntil: "load" });
    await page.waitForFunction(() => window.ktStudio && window.KTTTS, null, { timeout: 60000 });
    const result = await page.evaluate(drawInPage, project), files = {};
    for (const [name, data] of Object.entries(result.files)) {
      if (!/^[\w-]+\.(png|jpg)$/.test(name)) throw Error("Unexpected picture " + name);
      const bytes = Buffer.from(data.slice(data.indexOf(",") + 1), "base64");
      // The hash in the name gives a changed picture a new address: TTS caches by address.
      files[name] = `KTCustom_${team.id.slice(0, 8)}_${name.replace(/\.\w+$/, "")}_${sha(bytes).slice(0, 10)}${path.extname(name)}`;
      fs.writeFileSync(path.join(pictures, files[name]), bytes);
    }
    return { ...result, files };
  } finally { await page.close(); }
}

const PLACES = { selection: "operative_selection", rules: "faction_rules", tokens: "token_guide", strategic: "strategy_ploys", firefight: "firefight_ploys", equipment: "equipment", operatives: "datacards" };
const TAGS = { operative_selection: "KTCardsOperativeSelection", faction_rules: "KTCardsFactionRule", token_guide: "KTCardsTokenGuide", strategy_ploys: "KTCardsStrategyPloy", firefight_ploys: "KTCardsFirefightPloy", equipment: "KTCardsEquipment", datacards: "KTCardsDatacard" };
const SLOTS = { strategy_ploys: 4, firefight_ploys: 4, faction_rules: 3 };
const TITLES = { operative_selection: "Operatives", faction_rules: "Faction Rules", token_guide: "Token Guide", strategy_ploys: "Strategy Ploys", firefight_ploys: "Firefight Ploys", equipment: "Equipment", datacards: "Datacards" };

function buildTeam(team, pack) {
  const link = name => { if (!name) throw Error("A picture is missing"); return PICTURES + name; };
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
    return name.endsWith(".obj") ? MESHES[shapes[name.replace(/obj$/, "png")]] : link(pack.files[name]);
  };
  const extras = bag.ContainedObjects.map(fix), tokens = extras.find(item => item.Tags.includes("KTCardsTokenBag")), die = extras.find(item => item.Name === "Custom_Dice");
  if (tokens) pieces.push({ place: "token_bag", slot: 1, object: tokens });
  if (die) pieces.push({ place: "dice_team", slot: 1, object: { ...die, Tags: [...die.Tags, "KTDice_Team"] } });
  return { schema: 1, id: team.id, name: team.name.trim(), pieces: pieces.map(({ object: item, ...rest }) => ({ ...rest, json: JSON.stringify(item) })) };
}

async function update(pictures) {
  fs.mkdirSync(pictures, { recursive: true });
  const teams = await approvedTeams(), known = new Map(read(INDEX).teams.map(entry => [entry.id, entry]));
  if (teams.some(team => !/^[0-9a-f-]{36}$/.test(team.id))) throw Error("Unexpected team id");
  if (teams.length < known.size / 2) throw Error(`Studio lists only ${teams.length} of ${known.size} teams`);
  const list = [], failed = {}, news = [];
  let browser;
  try {
    for (const team of teams) {
      const old = known.get(team.id), name = team.name.trim(), file = `custom/${team.id}.json`, models = `custom/${team.id}-models.json`;
      const set = path.join(__dirname, "custom_sets", team.id + ".json");
      const source = fs.existsSync(set) ? `${MINIATURES}|${sha(fs.readFileSync(set)).slice(0, 12)}` : undefined;
      const cards = old?.stamp !== stamp(team) || old.name !== name, miniatures = source && (cards || old?.models?.source !== source);
      if (!cards && !miniatures) { list.push(old); continue; }
      const before = fs.existsSync(path.join(ROOT, models)) ? fs.readFileSync(path.join(ROOT, models)) : null;
      try {
        const entry = { ...old, id: team.id, name };
        let text;
        if (cards) {
          browser ||= await require(process.env.PLAYWRIGHT || "playwright-core").chromium.launch({ executablePath: CHROME });
          const pack = await draw(browser, team, pictures);
          text = JSON.stringify(buildTeam(team, pack));
          if (!pack.cards.length || text.includes("asset:")) throw Error("The team was not drawn completely");
          Object.assign(entry, { version: team.version || "", logo: pack.files["logo.png"] ? PICTURES + pack.files["logo.png"] : null, file, hash: sha(text).slice(0, 12), stamp: stamp(team) });
        }
        if (miniatures) {
          console.log(execFileSync(process.env.PYTHON || "python", ["-I", "-X", "utf8", path.join(__dirname, "build_custom_sets.py"), team.id], { encoding: "utf8" }));
          const sets = fs.readFileSync(path.join(ROOT, models), "utf8");
          entry.models = { file: models, hash: sha(sets).slice(0, 12), count: JSON.parse(sets).sets.reduce((sum, item) => sum + item.models.length, 0), source };
        }
        if (text) fs.writeFileSync(path.join(ROOT, file), text + "\n");
        list.push(entry);
        news.push(cards ? `${name} ${entry.version}`.trim() : name + " (miniatures)");
      } catch (error) {
        if (before) fs.writeFileSync(path.join(ROOT, models), before); else fs.rmSync(path.join(ROOT, models), { force: true });
        if (old) list.push(old);
        failed[team.id] = `${stamp(team)}|${source || ""}`;
        console.log(`::error::${name}: ${String(error.message || error).replace(/\s+/g, " ").slice(0, 600)}`);
      }
    }
  } finally { await browser?.close(); }
  for (const entry of known.values()) if (!teams.some(team => team.id === entry.id)) news.push(entry.name + " removed"); // the seal was revoked
  list.sort((a, b) => a.name.toLowerCase() < b.name.toLowerCase() ? -1 : 1);
  const keep = new Set(list.flatMap(team => [team.id + ".json", team.id + "-models.json"]));
  for (const name of fs.readdirSync(OUT)) if (/^[0-9a-f-]{36}(-models)?\.json$/.test(name) && !keep.has(name)) fs.unlinkSync(path.join(OUT, name));
  fs.writeFileSync(INDEX, JSON.stringify({ schema: 1, teams: list }, null, 1) + "\n");
  // Split only the final files, after any failed Studio updates have been rolled back.
  execFileSync(process.env.PYTHON || "python", ["-I", "-X", "utf8", path.join(__dirname, "split_sets.py"), "--custom"], { stdio: "inherit" });
  const reported = read(FAILED);
  fs.writeFileSync(FAILED, JSON.stringify(failed, null, 1) + "\n");
  console.log(news.length ? "Updated from Studio: " + news.join(", ") : "Nothing changed in Studio.");
  const output = (name, value) => process.env.GITHUB_OUTPUT && fs.appendFileSync(process.env.GITHUB_OUTPUT, `${name}=${String(value).replace(/\s+/g, " ")}\n`);
  output("news", news.join(", "));
  // A failure is reported once for each version of a team, not every hour.
  output("failed", Object.keys(failed).some(id => reported[id] !== failed[id]));
}

update(process.argv[2] || path.join(os.tmpdir(), "kt-custom-pictures")).catch(error => { console.log("::error::" + String(error.stack || error).replace(/\s+/g, " ")); process.exit(1); });
