import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";
const context = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library\s*/, ""), context);
const plain = value => JSON.parse(JSON.stringify(value));
const dated = [
    {id:"1",projectId:"work",text:"Deploy now",due:new Date(2026,9,7,14,5).getTime()},
    {id:"2",projectId:"work",text:"Notes",due:new Date(2026,9,8,23,59,59,999).getTime()},
    {id:"3",projectId:"inbox",text:"plain",due:null},
];
assert.deepEqual(plain(context.overdue(dated, new Date(2026,9,8,12,0).getTime())).map(t => t.text), ["Deploy now"]);
assert.deepEqual(plain(context.overdue(dated, new Date(2026,9,9).getTime())).map(t => t.text), ["Deploy now","Notes"]);
assert.equal(context.dayKey(new Date(2026,0,5,23,0)), "2026-01-05");
assert.equal(context.taskKey(dated[2]), "inbox/3|null");
assert.equal(context.taskKey({...dated[0],text:"Renamed task"}),context.taskKey(dated[0]));
assert.notEqual(context.taskKey({...dated[0],id:"other"}),context.taskKey(dated[0]));
const before = context.cpuSample("cpu 10 0 20 70 0 0 0 0 50 0\ncpu0 1 2 3");
const after = context.cpuSample("cpu 20 0 30 150 0 0 0 0 50 0");
assert.ok(Math.abs(context.cpuUsage(before,after)-20)<0.0001);
assert.equal(context.cpuUsage(after,before),0);
assert.equal(context.memory("MemTotal: 1000 kB\nMemAvailable: 600 kB\nMemFree: 200 kB").percent,40);
assert.equal(context.memory("").percent,0);
assert.equal(context.batteryBand(9,true,true),"critical");
assert.equal(context.batteryBand(20,true,true),"low");
assert.equal(context.batteryBand(21,true,true),"normal");
assert.equal(context.batteryBand(10,false,true),"charging");
assert.equal(context.batteryBand(100,false,true),"full");
assert.equal(context.batteryBand(0,true,false),"absent");
assert.equal(context.restoreState({temperature:9000,nightlight:"true",folder:8}).temperature,6000);
assert.equal(context.restoreState({nightlight:"true"}).nightlight,false);
assert.equal(context.restoreState({folder:8}).folder,"");
assert.equal(context.restoreState({wallpaperFolder:8}).wallpaperFolder, "");
assert.equal(context.restoreState({wallpaperFolder:"relative"}).wallpaperFolder, "");
assert.equal(context.restoreState({wallpaperFolder:"/Pictures #%, ;?"}).wallpaperFolder, "/Pictures #%, ;?");
assert.equal(context.restoreState(null).folder,"");
assert.equal(context.restoreState([]).nightlight,false);
assert.equal(context.restoreState("broken").temperature,4000);
assert.equal(context.restoreState({panelTextSize:9000}).panelTextSize,20);
assert.equal(context.restoreState({panelTextSize:"broken"}).panelTextSize,12);
assert.equal(context.restoreState({audioSource:42}).audioSource,"");
assert.deepEqual(plain(context.restoreState({monitorScales:[]}).monitorScales),{});
for (const value of [undefined, null, [], "broken", 42]) {
    assert.deepEqual(plain(context.restoreState({appLaunchCounts:value}).appLaunchCounts),{});
}
const appCounts = context.restoreState({appLaunchCounts:{zen:8, editor:3, archive:3,
    negative:-2, fractional:1.5, text:"7", infinite:Infinity, unsafe:2 ** 53, zero:0}}).appLaunchCounts;
assert.deepEqual(plain(appCounts),{zen:8, editor:3, archive:3});
const apps = [{id:"editor",name:"Editor"}, {id:"unused",name:"Alpha"},
    {id:"archive",name:"Archive"}, {id:"zen",name:"Zen"}];
const rankedApps = context.rankApplications(apps, appCounts);
assert.deepEqual(plain(rankedApps).map(app => app.id),["zen","archive","editor","unused"]);
assert.deepEqual(apps.map(app => app.id),["editor","unused","archive","zen"]);
assert.deepEqual(plain(context.rankApplications(apps, context.restoreState({}).appLaunchCounts)).map(app => app.id),
    ["unused","archive","editor","zen"]);
assert.deepEqual(plain(context.restoreState(JSON.parse(JSON.stringify({appLaunchCounts:appCounts}))).appLaunchCounts),
    plain(appCounts));
for (const value of [undefined, null, {}, "broken", 42]) {
    assert.deepEqual(plain(context.restoreState({favoriteItems:value}).favoriteItems), []);
}
assert.deepEqual(plain(context.restoreState({favoriteItems:["control:presentation", null, "", 4,
    "app:editor", "control:presentation"]}).favoriteItems), ["control:presentation", "app:editor"]);
assert.deepEqual(plain(context.restoreState({recentItems:["control:dnd"]}).favoriteItems), []);
let favoriteItems = [];
favoriteItems = context.toggleFavoriteItem(favoriteItems, "control:dnd");
favoriteItems = context.toggleFavoriteItem(favoriteItems, "app:editor");
favoriteItems = context.toggleFavoriteItem(favoriteItems, "control:presentation");
assert.deepEqual(plain(favoriteItems), ["control:dnd", "app:editor", "control:presentation"]);
const previousFavoriteItems = favoriteItems;
favoriteItems = context.toggleFavoriteItem(favoriteItems, "app:editor");
assert.deepEqual(plain(favoriteItems), ["control:dnd", "control:presentation"]);
assert.deepEqual(plain(previousFavoriteItems), ["control:dnd", "app:editor", "control:presentation"]);
let manyFavorites = [];
for (let id = 0; id < 60; id++) manyFavorites = context.toggleFavoriteItem(manyFavorites, "control:" + id);
assert.equal(manyFavorites.length, 50);
assert.deepEqual(plain(context.restoreState(JSON.parse(JSON.stringify({favoriteItems}))).favoriteItems), plain(favoriteItems));
const favoriteCatalog = [{favoriteKey:"control:5", title:"Live value", value:"On"},
    {favoriteKey:"app:editor", title:"Editor"}, {favoriteKey:"control:trigger", title:"Trigger", submenu:true}];
assert.deepEqual(plain(context.resolveFavoriteItems(["control:removed", "app:editor", "control:trigger", "control:5"], favoriteCatalog)),
    [favoriteCatalog[1], favoriteCatalog[2], favoriteCatalog[0]]);
assert.equal(context.resolveFavoriteItems(["control:5"], favoriteCatalog)[0], favoriteCatalog[0]);
for (const value of [undefined, null, [], "broken", 42]) {
    assert.deepEqual(plain(context.restoreState({workspaceNames:value}).workspaceNames), {});
}
const workspaceNames = context.restoreState({workspaceNames: JSON.parse('{"2":"  Event config  ","12":"中文 · planning","3":"   ","4":42,"0":"zero","-1":"scratchpad","01":"alias","2147483648":"too large","__proto__":"unsafe"}')}).workspaceNames;
assert.deepEqual(plain(workspaceNames), {2:"Event config", 12:"中文 · planning"});
assert.deepEqual(plain(context.restoreState(JSON.parse(JSON.stringify({workspaceNames}))).workspaceNames),
    plain(workspaceNames));
assert.equal(context.restoreState({workspaceNames:{2:"one\nline\tname"}}).workspaceNames[2], "one line name");
assert.equal(context.restoreState({workspaceNames:{2:"x".repeat(100)}}).workspaceNames[2].length, 80);
const liveWorkspaces = [{id:21,name:"21"}, {id:2,name:"2"}, {id:-99,name:"special:magic"}];
const desktops = context.workspaceEntries(liveWorkspaces, workspaceNames);
assert.deepEqual(plain(desktops).map(entry => entry.id), [1,2,3,4,5,6,7,8,9,10,12,21]);
assert.equal(desktops.find(entry => entry.id === 2).name, "Event config");
assert.equal(desktops.find(entry => entry.id === 12).workspace, null);
assert.equal(desktops.find(entry => entry.id === 21).workspace, liveWorkspaces[0]);
assert.deepEqual(liveWorkspaces.map(entry => entry.id), [21,2,-99]);
const appRows = rankedApps.map(app => ({...app,title:app.name,subtitle:"Application"}));
assert.equal(context.search(appRows,"editor")[0].id,"editor");
assert.deepEqual(plain(context.search(appRows,"application")).map(app => app.id),["zen","archive","editor","unused"]);
assert.deepEqual(plain(context.parseJson("broken",{})),{});
assert.equal(context.search([{title:"中文 test",subtitle:"note"}],"中文 note").length,1);
assert.equal(context.search([{title:"Do Not Disturb",keywords:"dnd quiet notifications"}],"DND").length,1);
assert.equal(context.search([{title:"Volume",subtitle:"Speakers",keywords:"sound output"}],"speaker output").length,1);
const controls = [{title:"Do Not Disturb",subtitle:"Silence notification popups; keep history"}, {title:"Notification history"}, {title:"Clear notifications",subtitle:"Dismiss saved history"}];
assert.equal(context.search(controls,"notification history")[0].title,"Notification history");
assert.deepEqual(plain(context.search(controls,"")),controls);
assert.deepEqual(plain(context.clipboardEntries("17\t  keep spaces  \n16\t[[ binary data 4 KiB png 20x20 ]]\ninvalid\nX\tbad key\n15\t中文\twith tab\n")), [
    {id:"17", title:"  keep spaces  ", image:false},
    {id:"16", title:"[[ binary data 4 KiB png 20x20 ]]", image:true},
    {id:"15", title:"中文\twith tab", image:false},
]);
assert.deepEqual(plain(context.clipboardEntries("")), []);
assert.equal(context.clipboardImageFile("/home/u/Pictures/shot 1#a.PNG\n"), "file:///home/u/Pictures/shot%201%23a.PNG");
assert.equal(context.clipboardImageFile("file:///home/u/a%20b.jpg"), "file:///home/u/a%20b.jpg");
assert.equal(context.clipboardImageFile("file:///a.png\nfile:///b.png"), "");
assert.equal(context.clipboardImageFile("relative/a.png"), "");
assert.equal(context.clipboardImageFile("/home/u/notes.txt"), "");
assert.equal(context.clipboardImageFile(""), "");
assert.equal(context.fileUrlPath("file:///home/u/a%20b.png"), "/home/u/a b.png");
assert.equal(context.fileUrlPath("file:///a%zz.png"), "/a%zz.png");
assert.deepEqual(plain(context.clipboardThumbs("16\t/run/user/1000/quickshell-clipboard-thumbs/16\nbad\n9\trelative\n")), {"16":"/run/user/1000/quickshell-clipboard-thumbs/16"});
const sheet=[{title:"A",section:"A",id:"section:A"},{title:"a1",group:"A"},{title:"a2",group:"A"},{title:"B",section:"B",id:"section:B"},{title:"b1",group:"B"}];
assert.deepEqual(plain(context.sectionRows(sheet,null,{})).map(r => [r.title,r.expanded,r.count]),[["A",false,2],["B",false,1]]);
assert.deepEqual(plain(context.sectionRows(sheet,null,{B:true})).map(r => r.title),["A","B","b1"]);
assert.deepEqual(plain(context.sectionRows(sheet,[sheet[4],sheet[2]],{})).map(r => [r.title,r.expanded,r.count]),[["A",true,1],["a2",undefined,undefined],["B",true,1],["b1",undefined,undefined]]);
assert.deepEqual(plain(context.sectionRows(sheet,[],{A:true})),[]);
assert.deepEqual(plain(context.sectionRows(sheet,[sheet[2],sheet[4]],{},{A:true})).map(r => [r.title,r.count,r.total,r.revealed]),[["A",1,2,true],["a1",undefined,undefined,undefined],["a2",undefined,undefined,undefined],["B",1,1,false],["b1",undefined,undefined,undefined]]);
assert.deepEqual(plain(context.sectionRows(sheet,[sheet[4]],{},{A:true})).map(r => r.title),["B","b1"]);
const network=context.networkSample("wlan0: 100 0 0 0 0 0 0 0 200 0 0 0\nlo: 999 0 0 0 0 0 0 0 999");
assert.deepEqual(plain(network),{wlan0:{rx:100,tx:200}});
assert.equal(context.networkRate(network,{wlan0:{rx:300,tx:400}},2),"↓ 100 B/s  ↑ 100 B/s");
console.log("Quickshell parsing, state recovery, metrics and search assertions passed");

let alert=context.batteryAlert({},"low");
assert.equal(alert.alert,"low");
assert.equal(context.batteryAlert(alert.state,"low").alert,"");
alert=context.batteryAlert(alert.state,"critical");
assert.equal(alert.alert,"critical");
assert.equal(context.batteryAlert(alert.state,"low").alert,"");
alert=context.batteryAlert(alert.state,"charging");
assert.equal(context.batteryAlert(alert.state,"critical").alert,"critical");
console.log("Battery threshold hysteresis and charging reset passed");
