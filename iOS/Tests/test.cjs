const fs=require('fs'),vm=require('vm'),assert=require('assert').strict
const ctx=vm.createContext({})
for(const f of ['xlsx.full.min','Engine','Bridge'])vm.runInContext(fs.readFileSync(__dirname+'/../Resources/'+f+'.js','utf8'),ctx)
const now=Date.UTC(2026,11,26,12,5)
assert.equal(JSON.parse(ctx.demoCrew(now)).count,7)
for(const mode of ['CP','CM','ALL']){
 const rows=JSON.parse(ctx.flightsJSON(mode,'PQC',now))
 assert.equal(rows.find(f=>f.number==='450').route.at(-1).number,'511')
 for(const f of rows){
  if(!f.brief){assert.equal(f.chain,null);continue}
  assert.equal(f.chain[0],f.id)
  assert(f.chain.every(id=>rows.some(x=>x.id===id)))
 }
 assert(rows.some(f=>f.number==='1244' && f.waiting))
}
ctx.signal('reg/VN-A286',JSON.stringify({ac:[{r:'VN-A286',flight:'SPQ511',alt_baro:23000,seen:0}]}),now)
assert.equal(JSON.parse(ctx.flightsJSON('CP','PQC',now)).find(f=>f.number==='450').detail,'Đang bay đến PQC')
for(const file of process.argv.slice(2)){
 const info=JSON.parse(ctx.loadCrew(fs.readFileSync(file).toString('base64')))
 const rows=JSON.parse(ctx.flightsJSON('CP','PQC',now))
 console.log(info.count, rows.length)
 if(info.count===134)assert.equal(rows.find(f=>f.number==='450').route.at(-1).number,'511')
}
const X=ctx.XLSX,w=X.utils.book_new()
X.utils.book_append_sheet(w,X.utils.aoa_to_sheet([['Vị trí','Mã NV','Họ tên',26,27,28,29,30,31,1],['PQC','1234','DEMO','M','E','OFF']]),'Roster')
assert.equal(JSON.parse(ctx.loadRoster(X.write(w,{type:'base64',bookType:'xlsx'}),2026,9)).employees[0].shifts[1],'E')
console.log('OK')
for (const [year,month] of [[2027,1],[2027,2],[2027,3],[2028,3],[2027,5]]) {
 const dates=[]
 for(let t=Date.UTC(year,month-2,26);t<Date.UTC(year,month-1,26);t+=86400000)
  dates.push(new Date(t).toISOString().slice(0,10))
 const codes=dates.map((_,i)=>['M','E','OFF','HC'][i%4])
 const book=X.utils.book_new()
 X.utils.book_append_sheet(book,X.utils.aoa_to_sheet([
  ['Vị trí','Mã NV','Họ tên',...dates.map(d=>Number(d.slice(-2)))],
  ['PQC','1234','DEMO',...codes]
 ]),'Roster')
 const r=JSON.parse(ctx.loadRoster(X.write(book,{type:'base64',bookType:'xlsx'}),year,month))
 assert.deepEqual(r.dates,dates)
 assert.deepEqual(r.employees[0].shifts,codes)
}
console.log('Roster periods OK')
function crewRows(legs,mode='CP'){
 const book=X.utils.book_new()
 const rows=[['DATE','FLT','REG','DEP','ARR','STD','STA','CREW']]
 for(const [no,from,to,start,end,cp,fo,day='2026-12-26',tail='VN-A100'] of legs){
  const row=[day,no,tail,from,to,start,end]
  if(cp)rows.push([...row,'AN (CP+) '+cp])
  if(fo)rows.push([...row,'BINH (FO) '+fo])
  if(no==='910')rows.push([...row,'DEMO (CM) 9001'])
 }
 X.utils.book_append_sheet(book,X.utils.aoa_to_sheet(rows),'Crew')
 ctx.loadCrew(X.write(book,{type:'base64',bookType:'xlsx'}))
 return JSON.parse(ctx.flightsJSON(mode,'PQC',now))
}
const first=['101','PQC','HAN','01:00','03:00','1001','2001']
const back=['102','HAN','PQC','04:00','06:00','1001','2001']
const other=['401','PQC','DAD','02:00','03:30','1002','2002']
const mixed=crewRows([['910',...first.slice(1)],back])
assert.deepEqual(mixed[0].chain,mixed.map(f=>f.id))
assert.equal(mixed[0].crew.length,3)
assert(mixed[0].crew.includes('CM  DEMO  9001'))
assert.equal(mixed[1].crew.length,2)
const list=crewRows([back,other,first,first])
assert.equal(list.length,3)
assert.deepEqual(list[0].crew,['CP+  AN  1001','FO  BINH  2001'])
assert.equal(list[0].duty.id,list[2].duty.id)
assert.notEqual(list[0].duty.id,list[1].duty.id)
assert(list[0].brief && !list[2].brief)
for(const change of [{6:'2003'},{2:'SGN',1:'DAD'},{3:'02:00'},{3:'10:00',4:'12:00'},{7:'2026-12-27'}]){
 const changed=Object.assign([...back],change)
 const pair=crewRows([first,changed],'CP')
 if(pair.length===2)assert.notEqual(pair[0].duty.id,pair[1].duty.id)
 else assert(change[7]||change[3]==='10:00')
}
assert.equal(crewRows([[...first.slice(0,6),null]])[0].duty,null)
assert.equal(crewRows([first,back],'ALL')[0].duty,null)
const overnight=crewRows([['701','PQC','HAN','21:00','23:00','1001','2001'],['702','HAN','PQC','00:30','02:30','1001','2001','2026-12-27','VN-A102']])
assert.equal(overnight[0].duty.id,overnight[1].duty.id)
console.log('Crew grouping OK')
function singleCrewCell(text){
 const workbook=X.utils.book_new()
 X.utils.book_append_sheet(workbook,X.utils.aoa_to_sheet([
  ['DATE','FLT','REG','DEP','ARR','STD','STA','CREW'],
  [...['2026-12-26','101','VN-A100','PQC','HAN','01:00','03:00'],text]
 ]),'Demo')
 ctx.loadCrew(X.write(workbook,{type:'base64',bookType:'xlsx'}))
 return JSON.parse(ctx.flightsJSON('CP','PQC',now))[0]
}
assert.equal(singleCrewCell('AN (CP+) 1001; BINH (FO,DHC) 2001').duty,null)
const cell=singleCrewCell('AN (CP+) 1001; BINH (FO) 2001; NAM (FO,DHC) 2002')
assert.equal(cell.duty.fo,'BINH')
assert.equal(cell.duty.cpID,'1001')
assert.equal(singleCrewCell('AN (CP) 1001; BINH (FO) 2001; NAM (FO) 2002').duty,null)
const days=crewRows([first,Object.assign([...first],{7:'2026-12-27'})])
assert.equal(days.length,2)
assert.notEqual(days[0].duty.id,days[1].duty.id)
console.log('DHC, ambiguous crew and repeated flight numbers OK')
// UTC and base-local dates can cross midnight. This workbook contains only test data.
const clocks=X.utils.book_new()
X.utils.book_append_sheet(clocks,X.utils.aoa_to_sheet([
 ['Times in UTC'],
 ['DATE','FLT','REG','DEP','ARR','STD','STA','DATE','STD','STA','CREW'],
 [null,null,null,null,null,null,null,'Loc Bs','Loc Bs','Loc Bs','name'],
 ['2026-12-28','450','TEST01','PQC','ICN','19:40','00:55','2026-12-29','02:40','07:55','DEMO (CP+) 1234'],
 ['2026-12-28','1202','TEST02','PQC','HAN','01:20','03:25','2026-12-28','08:20','10:25','DEMO (CP+) 5678']
]),'Times')
assert.equal(JSON.parse(ctx.loadCrew(X.write(clocks,{type:'base64',bookType:'xlsx'}))).removed,3)
const timed=JSON.parse(ctx.flightsJSON('CP','PQC',now))
assert.deepEqual(timed.map(x=>x.number),['1202','450'])
assert.equal(timed[1].start,Date.UTC(2026,11,28,19,40))
assert.equal(timed[1].brief,Date.UTC(2026,11,28,18,0))
assert.equal(timed[1].end,Date.UTC(2026,11,29,0,55))
console.log('Local base date rollover OK')

const org=X.utils.book_new()
X.utils.book_append_sheet(org,X.utils.aoa_to_sheet([
 ['Phòng ban','Vị trí','Mã NV','Họ tên',26,27,28,29,30,31,1],
 ['PQC','Trưởng ca','1101','DEMO A','M'],
 ['','Điều phối','1102','DEMO B','E'],
 ['','','1103','DEMO C','OFF'],
 ['SGN','','1104','DEMO D','M']
]),'Roster')
const staff=JSON.parse(ctx.loadRoster(X.write(org,{type:'base64',bookType:'xlsx'}),2026,9)).employees
assert.deepEqual(staff.map(p=>[p.dept,p.position]),[['PQC','Trưởng ca'],['PQC','Điều phối'],['PQC','Điều phối'],['SGN',null]])
console.log('Roster departments and positions OK')

// Replay flight 450 with a late arrival, missing signals and different aircraft.
{
  ctx.demoCrew(now)
  const flight=t=>JSON.parse(ctx.flightsJSON('CP','PQC',t)).find(f=>f.number==='450')
  const {start,end,query}=flight(now)
  const at=end+20*60000
  const arrival={r:'VN-A286',flight:'SPQ450',alt_baro:'ground',seen:0,seen_pos:0,lat:37.469101,lon:126.450996}
  const signal=(changes,t=at)=>{
    ctx.signal(query,JSON.stringify({now:t,ac:[{...arrival,...changes}]}),t)
    return flight(t)
  }
  assert.equal(flight(start+60000).status,'Đang bay')
  assert.equal(flight(end).detail,'Đến ICN · theo lịch')
  assert.equal(flight(end).estimate,true)
  assert.equal(flight(end).refreshSeconds,120)
  assert.equal(flight(end+180*60000).eligible,true)
  assert.equal(flight(end+181*60000).eligible,false)
  for (const t of [end+15*60000,at,end+7*3600000]) {
    assert.equal(flight(t).status,'Chưa xác nhận đáp')
    assert.notEqual(flight(t).kind,'done')
  }
  for(const changes of [{flight:'SPQ511'},{r:'VN-A970'},{lat:10.17,lon:103.99},{seen_pos:151},{seen:151},{lat:null},{flight:''}])
    assert.notEqual(signal(changes).kind,'done')
  ctx.signal(query,JSON.stringify({now:at-151000,ac:[arrival]}),at)
  assert.notEqual(flight(at).kind,'done')
  assert.equal(signal({alt_baro:8000}).status,'Đang bay')
  assert.equal(flight(at).detail,'Đến ICN · ADS-B')
  assert.equal(flight(at+151000).status,'Chưa xác nhận đáp')
  assert.equal(signal({flight:'SPQ0450 ',alt_baro:12000},end+2*3600000).live,true)
  assert.equal(signal({flight:'9G450',alt_baro:1100},end+2*3600000).status,'Đang bay')
  assert.equal(signal({},end+2*3600000+60000).status,'Đã đáp')
  assert.notEqual(signal({alt_baro:8000},end+7*3600000).kind,'done')
  console.log('PASS flight 450: late, airborne, stale, mismatched, ground at ICN')
}

{
 const dates=Array.from({length:29},(_,i)=>new Date(Date.UTC(2028,1,26+i)).toISOString().slice(0,10))
 const emp={id:'0008',dept:'DSP PQC',name:'Test',canEdit:true,shifts:dates.map(()=>'M')}
 const input=JSON.stringify({employees:[emp,{...emp,canEdit:false,id:'9999',dept:'Other'}],codes:['E','M','X11','OFF'],dates})
 const book=X.read(JSON.parse(ctx.scopedExcel(input,'')),{type:'base64'})
 const ws=book.Sheets[book.SheetNames[0]]
 assert.equal(ws.B3.v,'0008')
 assert.equal(ws.B4,undefined)
 const parse=()=>JSON.parse(ctx.scopedExcel(input,X.write(book,{bookType:'xlsx',type:'base64'})))
 assert.throws(parse,/Không có ca/)
 ws.D3={t:'s',v:'x11'};ws.F3={t:'s',v:'-'}
 assert.deepEqual(parse().map(({staff,day,oldShift,shift})=>({staff,day,oldShift,shift})),[{staff:'0008',day:dates[0],oldShift:'M',shift:'X11'},{staff:'0008',day:dates[2],oldShift:'M',shift:''}])
 ws.F3.v='???';assert.throws(parse,/F3/)
 ws.F3.v='-';ws.B3.v='9999';assert.equal(parse()[0].staff,'0008')
 delete ws.B3;assert.equal(parse()[0].staff,'0008')
 ws.A3.v='Other';assert.throws(parse,/quyền/)
 ws.A3.v='DSP PQC';ws.C3.v='New User';assert.throws(parse,/quyền/)
 const added=JSON.parse(ctx.scopedExcel(JSON.stringify({...JSON.parse(input),addDepts:['DSP PQC']}),X.write(book,{bookType:'xlsx',type:'base64'})))
 assert.equal(added[0].add,true);assert.equal(added[0].staff,'')
 assert.equal(added.length,1)
 ws.D1.v++;assert.throws(parse,/sai kỳ/)
 console.log('PASS scoped Excel export, upload, custom codes, employee and period checks')
}

// Structural regression guard. A device run is still needed for UIKit animation.
{
 const swift=f=>fs.readFileSync(__dirname+'/../App/'+f+'.swift','utf8')
 const duty=swift('DutyMonth'),root=swift('WorkHub')
 const grid=duty.slice(duty.indexOf('struct DutyTable:'),duty.indexOf('struct EditorChange:'))
 assert(grid.includes('@Binding var dutySheet:DutySheet?'))
 assert(!grid.includes('.sheet('),'DutyTable is inside a lazy List and must not host the editor')
 for(const screen of [root.slice(root.indexOf('struct Schedule:')),duty.slice(duty.indexOf('struct ScopedSchedule:'))]){
  assert(screen.includes('@State private var dutySheet:DutySheet?'))
  assert(screen.includes('dutySheet:$dutySheet'))
  assert.equal(screen.match(/\.sheet\(item:\$dutySheet\)/g)?.length,1)
 }
 assert(grid.includes('guard dutySheet == nil, person.shifts.indices.contains(index)'))
 for(const route of ['edit','request','scoped','employee','scopedEmployee'])assert(grid.includes('destination:.'+route+'('))
 console.log('PASS schedule presentation ownership and role routes (source check)')
}
