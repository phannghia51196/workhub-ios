// Public bridge. All inputs are data, never executable code.
function workbook(data) {
  const wb=XLSX.read(data,{type:'base64',cellDates:true,cellHTML:false});
  const sheet=wb.Sheets[wb.SheetNames[0]];
  if (!sheet?.['!ref']) throw Error('Không có bảng dữ liệu.');
  const end=XLSX.utils.decode_range(sheet['!ref']).e;
  if(end.r>30000 || end.c>160) throw Error('Bảng quá lớn.');
  return wb;
}
function loadRoster(data,year,month) {
  return JSON.stringify(parseRosterWorkbook(workbook(data),year,month));
}
function loadCrew(data) {
  const previous=rawFlights;
  try {
    const wb=workbook(data);
    const rows=XLSX.utils.sheet_to_json(wb.Sheets[wb.SheetNames[0]],{header:1,raw:true,defval:null});
    const removed=parseCrewlist(rows);
    rawFlights=rawFlights.filter(f=>f.stdDt && f.flt && f.dep && f.arr);
    if(!rawFlights.some(f=>f.crewMembers?.length)) throw Error('Không đọc được tổ bay. Kiểm tra cột Crew.');
    liveState.clear();
    return JSON.stringify({count:rawFlights.length,removed,stations:[...new Set(rawFlights.map(f=>f.dep))].sort()});
  } catch(e) {rawFlights=previous;throw e}
}
function demoCrew(now) {
  const wb=XLSX.utils.book_new();
  const rows=[['DATE','FLT','REG','DEP','ARR','STD','STA','CREW']];
  for(const [n,reg,dep,arr,delta,duration,id] of [
    ['511','VN-A286','TPE','PQC',-115,165,1],['450','VN-A286','PQC','ICN',136,310,2],
    ['1244','VN-A281','PQC','HAN',212,125,3],['708','VN-A281','BKK','PQC',70,75,4],
    ['225','VN-A970','PQC','DAD',300,95,5],['226','VN-A970','DAD','PQC',435,95,5],
    ['709','VN-A281','PQC','BKK',-120,75,4]]) {
    const when=new Date(now+delta*MIN);
    rows.push([when.toISOString().slice(0,10),n,reg,dep,arr,when.toISOString().slice(11,16),new Date(+when+duration*MIN).toISOString().slice(11,16),'DEMO (CP+) '+(1000+id)]);
    rows.push([null,null,null,null,null,null,null,'DEMO (FO) '+(3000+id)]);
    rows.push([null,null,null,null,null,null,null,'DEMO (CM) '+(2000+id)]);
  }
  XLSX.utils.book_append_sheet(wb,XLSX.utils.aoa_to_sheet(rows),'Flights');
  return loadCrew(XLSX.write(wb,{type:'base64',bookType:'xlsx'}));
}
function signal(query,body,now) {
  const data=JSON.parse(body);
  const found=(data.ac||[]).filter(a=>query.startsWith('reg/')?normalize(a.r)===normalize(query.slice(4)):flightId(a.flight)===flightId(query));
  const stamp=data.now>1e12?data.now:data.now*1000;
  const delay=Number.isFinite(stamp)?Math.max(0,now-stamp):0;
  const stale=Number.isFinite(stamp)&&Math.abs(now-stamp)>150000;
  liveState.set(query,{ac:!stale&&found.length===1?found[0]:null,at:now,delay});
  return 'true';
}
// Build before station/search filters so a hidden reassignment still separates groups.
function pilotDuties(flights) {
  const last = new Map(), duties = new Map();
  for (const f of [...flights].sort((a,b)=>a.stdDt-b.stdDt)) {
    const operating = getRelevantMembers(f,'CP').filter(m=>!m.dhc);
    const captains = operating.filter(m=>/^CPT?\+?$/.test(m.roleBase));
    const officers = operating.filter(m=>m.roleBase==='FO');
    if (captains.length===1 && officers.length===1 && captains[0].id!==officers[0].id) {
      const cp=captains[0], fo=officers[0], prev=last.get(cp.id);
      const prior = prev && duties.get(prev);
      const gap = prev?.staDt ? f.stdDt-prev.staDt : Infinity;
      const continues = prior && prev===last.get(fo.id) && prior.cpID===cp.id &&
        prior.foID===fo.id && prev.arr===f.dep && gap>=0 && gap<=360*MIN;
      duties.set(f, continues ? prior : {
        id:[cp.id,fo.id,utc(f.stdDt),f.dep,f.arr,f.flt].join('|'),
        cpID:cp.id,foID:fo.id,cp:cp.name||cp.id,fo:fo.name||fo.id
      });
    }
    for (const id of f.staffIds) last.set(id,f);
  }
  return duties;
}
function flightsJSON(mode,station,now) {
  if(!rawFlights.length)return '[]';
  const legs=new Map();
  const identities=new Map();
  const duties=mode==='CP' ? pilotDuties(rawFlights) : new Map();
  const groups=mode==='ALL'?[{seq:rawFlights}]:computeDutyChains(mode,station).results;
  for(const g of groups) {
    const chain=[];
    for(const [idx,f] of g.seq.entries()){
      const start=utc(f.stdDt), end=utc(f.staDt)||start+120*MIN;
      const tr={dataset:{utc:start,sta:utc(f.staDt)||0,reg:f.reg.toUpperCase(),dep:f.dep,arr:f.arr,flt:f.flt}};
      const original=legKey(f.reg,start,f.flt);
      if (!identities.has(original)) identities.set(original,f);
      const key=identities.get(original)===f ? original : [original,f.dep,f.arr].join('|');
      chain.push(key);
      const st=statusOf(tr,now);
      const prev=previousLeg(tr), query=queryOf(tr);
      const route=[];
      for(let leg=prev;leg && route.length<6;leg=inbound.get(leg.key)){
        route.unshift({number:leg.number,from:leg.from,to:leg.to,start:leg.start});
      }
      const crew=(f.crewMembers?.length ? f.crewMembers : getRelevantMembers(f,mode)).map(m=>[m.roleBase+(m.dhc?' DHC':''),m.name,m.id].join('  '));
      const brief=idx===0 && mode!=='ALL'?start-brfOffsetMinFor(f.arr)*MIN:null;
      if(legs.has(key)&&!brief)continue;
      legs.set(key,{id:key,chain:brief ? chain : null,duty:duties.get(f)||null,number:callsignOf(f.flt).number,reg:f.reg,from:f.dep,to:f.arr,start,end,brief,crew,route,
        status:st.text,kind:st.cls,detail:st.detail||(st.estimate?'Đến '+f.arr+' · theo lịch':st.live?'Đến '+f.arr+' · ADS-B':st.landed?'Tại '+f.arr+' · ADS-B':'Chưa xác nhận'),
        estimate:!!st.estimate,waiting:!!st.waiting,query,target:st.target||callsignOf(f.flt).number,live:!!st.live,
        refreshSeconds:!prev&&now<start-180*MIN?900:120,
        eligible:!!start&&now>=trackingStart(tr,start,prev)&&now<=trackingEnd(end),checked:liveState.get(query)?.at||null});
    }
  }
  return JSON.stringify([...legs.values()].sort((a,b)=>a.start-b.start));
}

function scopedExcel(json,base64){
 const r=JSON.parse(json),days=r.dates,people=r.employees.filter(e=>e.canEdit)
 const norm=v=>String(v??'').normalize('NFC').trim().replace(/\s+/g,' ').toUpperCase()
 const addDepts=r.addDepts||[]
 if(!people.length&&!addDepts.length&&!r.canAddDepartments)throw Error('Kỳ này không có nhân viên thuộc quyền sửa của bạn.')
 const serial=d=>Date.parse(d+'T00:00:00Z')/86400000+25569
 if(!base64){
  const rows=[['Vị trí trực','Mã nhân viên','Họ tên',...days.map(serial)],['','','',...days.map(d=>['CN','T2','T3','T4','T5','T6','T7'][new Date(d+'T00:00:00Z').getUTCDay()])]]
  for(const p of people)rows.push([p.sourceDept||p.dept,String(p.id),p.name,...days.map(()=>'')])
  const sheet=XLSX.utils.aoa_to_sheet(rows),book=XLSX.utils.book_new()
  days.forEach((_,i)=>sheet[XLSX.utils.encode_cell({r:0,c:i+3})].z='dd/mm')
  sheet['!cols']=[{wch:20},{wch:16},{wch:29},...days.map(()=>({wch:8}))]
  XLSX.utils.book_append_sheet(book,sheet,'Lịch trực')
  XLSX.utils.book_append_sheet(book,XLSX.utils.aoa_to_sheet([['Ô trống giữ nguyên ca. Nhập dấu - để xóa ca.'],['Đối chiếu theo bộ phận và họ tên. Mã nhân viên có thể bỏ trống. Không đổi ngày.'],['Mã ca'],...r.codes.map(c=>[c])]),'Hướng dẫn')
  return JSON.stringify(XLSX.write(book,{bookType:'xlsx',type:'base64'}))
 }
 const wb=XLSX.read(base64,{type:'base64',cellHTML:false,cellDates:false})
 const sheet=wb.Sheets[wb.SheetNames[0]]
 if(!sheet?.['!ref'])throw Error('File trống.')
 const end=XLSX.utils.decode_range(sheet['!ref']).e
 const cell=(row,col)=>sheet[XLSX.utils.encode_cell({r:row,c:col})]
 if(end.r>5000||end.c!==days.length+2||cell(0,2)?.v!=='Họ tên'||wb.Workbook?.WBProps?.date1904||!days.every((d,i)=>cell(0,i+3)?.v===serial(d)))throw Error('Mẫu sai kỳ hoặc sai cột ngày. Hãy tải mẫu mới.')
 const changes=[],seen=new Set()
 for(let row=2;row<=end.r;row++){
  if(!days.some((_,i)=>cell(row,i+3)?.f||String(cell(row,i+3)?.v??'').trim()))continue
  const dept=norm(cell(row,0)?.v),name=String(cell(row,2)?.v??'').normalize('NFC').trim().replace(/\s+/g,' ')
  const label='Dòng '+(row+1)+' · '
  if(!dept||!name||cell(row,0)?.f||cell(row,2)?.f)throw Error(label+'Kiểm tra bộ phận và họ tên.')
  const matches=r.employees.filter(p=>norm(p.dept)===dept&&norm(p.name)===norm(name))
  const k=JSON.stringify([dept,norm(name)])
  if(matches.length>1||seen.has(k))throw Error(label+'Trùng họ tên trong bộ phận. Hãy đối chiếu lại danh sách.')
  seen.add(k)
  const add=matches.length===0
  const assigned=addDepts.find(d=>norm(d)===dept)
  const newDept=r.canAddDepartments===true&&add&&!assigned&&!r.employees.some(e=>norm(e.dept)===dept)&&!(r.knownDepartments||[]).some(d=>norm(d)===dept)
  const target=assigned||(newDept?dept:null)
  if(add&&!target)throw Error(label+'Kiểm tra lại họ tên. Bạn chưa có quyền thêm người vào bộ phận này.')
  if(!add&&!matches[0].canEdit)throw Error(label+'Bạn chưa có quyền sửa lịch của nhân viên này.')
  if(add&&(!/^[\p{L}\p{M}\p{N} .-]{2,100}$/u.test(name)||!/\p{L}/u.test(name)))throw Error(label+'Tên nhân viên mới không hợp lệ.')
  const p=matches[0]||{name,dept:target,id:'',shifts:days.map(()=>'')}
  days.forEach((day,i)=>{
   const c=cell(row,i+3)
   let shift=String(c?.v??'').trim().toUpperCase()
   if(c?.f||c?.t==='e'||(shift&&shift!=='-'&&!r.codes.includes(shift)))throw Error('Kiểm tra ô '+XLSX.utils.encode_cell({r:row,c:i+3})+'. Nhập mã ca có trong lịch mẫu, không dùng công thức.')
   if(!shift)return
   if(shift==='-')shift=''
   const oldShift=p.shifts[i]
   if(shift!==oldShift)changes.push({...(newDept?{newDept:true}:{}),staff:String(p.id??''),name:p.name,dept:p.dept,add,day,oldShift,shift})
  })
 }
 if(!changes.length)throw Error('Không có ca nào thay đổi. Để xóa ca, nhập dấu - vào ô tương ứng.')
 if(changes.length>4000)throw Error('Mỗi lần chỉ nạp tối đa 4.000 thay đổi.')
 return JSON.stringify(changes)
}
