function reorder_gap_sync_test(map,double_buffer,where,varargin)
%REORDER_GAP_SYNC_TEST Sync placement around enable gaps.
% Every vector is preceded by a 2-cycle enable gap and has a 1-cycle gap
% before its last sample; one vector also has a gap before its middle
% sample. Input samples carry unique labels (1000*vector + sample), so the
% expected output vectors are found by value, independently of sync_out.
%   'valid', 'gap', 'held'  The sync is on the previous vector's last sample,
%       on the en=0 cycle just before the first sample, or held from the en=0
%       cycle before the last sample through that sample. All three mark the
%       same boundary; tested one-shot, every vector and at the old cadence.
%   'first_gap_last'  The first sync sits alone on the en=0 cycle before a
%       vector's last sample. The first sync always resets, so that sample
%       becomes element 0.
%   'iso_gap_last'  After the first sync, the same placement marks the
%       boundary after that sample, so the framing must not change.
%   'move_gap'  A sync on the en=0 cycle before a vector's middle sample
%       moves the boundary there; later syncs on the new boundary must not
%       reset it again.
% Extra arguments are reorder mask parameter name/value pairs. Errors on any
% mismatch.
N=numel(map);
assert(N>=4 || ~strcmp(where,'move_gap'),'move_gap needs a vector length of at least 4');
mask=struct('n_inputs','1','n_bits','32','map_latency','2','bram_latency','2', ...
  'fanout_latency','0','bram_map','on');
for k=1:2:numel(varargin), mask.(varargin{k})=varargin{k+1}; end
lanes=str2double(mask.n_inputs);
work=tempname; mkdir(work); [~,name]=fileparts(work); model=['rg_' name];
original=pwd; cleanup=onCleanup(@()finish(model,original,work)); %#ok<NASGU>
cd(work); load_system('xbsIndex_r4'); load_system('casper_library_reorder');
new_system(model); set_param(model,'Solver','FixedStepDiscrete','FixedStep','1');
attach_hub(model,work);
add_block('casper_library_reorder/reorder',[model '/dut']);
args=[fieldnames(mask) struct2cell(mask)]';
set_param([model '/dut'],'LinkStatus','inactive','map',mat2str(map), ...
  'double_buffer',num2str(double_buffer),args{:});
source(model,'si','Boolean',1); source(model,'en','Boolean',2); source(model,'data','Unsigned',3:2+lanes);
logtap(model,'so','dut/1'); logtap(model,'valid','dut/2');
for l=0:lanes-1, logtap(model,sprintf('out%d',l),sprintf('dut/%d',3+l)); end
% vector f (1-based): 2 gap cycles, then N samples with one stall before the
% last, and in vector fm one more before sample sm
G=2; frames=40; fm=20; sm=floor(N/2); en=[]; data=[];
for f=1:frames
  en=[en; zeros(G,1)]; data=[data; zeros(G,1)]; %#ok<AGROW>
  for s=0:N-1
    if s==N-1 || (f==fm && s==sm), en=[en;0]; data=[data;0]; end %#ok<AGROW>
    en=[en;1]; data=[data;1000*f+s]; %#ok<AGROW>
  end
end
T=numel(en)+40*N; en=[en; zeros(T+1-numel(en),1)]; data=[data; zeros(T+1-numel(data),1)];
t=(0:T)'; f0=3; labels=data(en==1); cyc=(find(en==1)-1)';   % cyc(k): 0-based cycle of label k
ki=@(f,s) (f-1)*N+s+1;                                   % index of vector f, sample s in labels
if double_buffer, ord=2; else, ord=max(2,compute_order(map)); end
nfull=@(k0) floor((numel(labels)-k0+1)/N);
% each case: {name, sync cycles (0-based), segments [k0 first last],
%             check markers against the framing, syncs that must be on en=0}
switch where
  case {'valid','gap','held'}
    cases={'one_shot',f0; 'per_vector',f0:f0+25; 'old_cadence',f0:ord:f0+25};
    for c=1:size(cases,1)
      fr=cases{c,2}; last=cyc(ki(fr-1,N-1));
      switch where
        case 'valid', s=last;
        case 'gap', s=cyc(ki(fr,0))-1;
        case 'held', s=[last-1 last];
      end
      gap=[]; if strcmp(where,'gap'), gap=s; elseif strcmp(where,'held'), gap=last-1; end
      k0=ki(f0,0); cases(c,2:5)={s, [k0 2 nfull(k0)-1], true, gap};
    end
  case 'first_gap_last'
    k0=ki(f0-1,N-1); cases={'first_sync',cyc(k0)-1,[k0 2 nfull(k0)-1],false,cyc(k0)-1};
  case 'iso_gap_last'
    fr=f0:f0+25; s=cyc(ki(fr-1,N-1)); fi=11; s(fi)=s(fi)-1;
    k0=ki(f0,0); cases={'per_vector',s,[k0 2 nfull(k0)-1],false,s(fi)};
  case 'move_gap'
    k0=ki(f0,0); k1=ki(fm,sm); jm=fm-f0+1;
    % the syncs on the new boundary start two vectors after the move, so
    % that none is close enough to the move to merge with it
    s=[cyc(ki(f0-1,N-1)) cyc(k1)-1 cyc(k1+(2:10)*N-1)];
    cases={'move',s,[k0 2 jm-2; k1 2 nfull(k1)-1],false,cyc(k1)-1};
  otherwise
    error('unknown placement %s',where);
end
for c=1:size(cases,1)
  pos=cases{c,2}; gap=cases{c,5}; si=zeros(size(t)); si(pos+1)=1;
  assert(all(en(gap+1)==0) && all(en(setdiff(pos,gap)+1)==1),'Bad stimulus');
  sim_in=Simulink.SimulationInput(model);
  sim_in=sim_in.setVariable('si',[t si]); sim_in=sim_in.setVariable('en',[t en]);
  sim_in=sim_in.setVariable('data',[t data]);
  sim_in=sim_in.setModelParameter('SignalLogging','on','SignalLoggingName','logsout','StopTime',num2str(T));
  result=sim(sim_in); logs=result.logsout;
  vo=find(values(logs,'valid')==1); out=values(logs,'out0'); vals=out(vo);
  for l=1:lanes-1
    other=values(logs,sprintf('out%d',l));
    assert(isequal(other(vo),vals),'Lane %d differs from lane 0',l);
  end
  msg=sprintf('%s, where=%s, order=%d, db=%d',cases{c,1},where,compute_order(map),double_buffer);
  for g=1:size(cases{c,3},1)
    seg=cases{c,3}(g,:); start=check_segment(vals,labels,map,seg(1),seg(2),seg(3),msg);
  end
  % sync_out may stay high across output gaps: one marker per high run. The
  % first valid output at or after a run's last cycle is the last element of
  % the vector before the announced one, so the announced vector starts at
  % the second valid output at or after the marker.
  so=find(values(logs,'so')==1); so=so([diff(so)>1; true]);
  pulses=numel(pos)-strcmp(where,'held')*numel(pos)/2;
  assert(numel(so)==pulses,'Sync count mismatch (%s): %d in, %d out',msg,pulses,numel(so));
  if cases{c,4}
    for k=1:numel(so)
      p=find(vo>=so(k),2);
      assert(numel(p)==2 && mod(p(2)-start,N)==0,'Sync/data alignment mismatch (%s)',msg);
    end
  end
  fprintf('REORDER_GAP_SYNC_CASE %s PASS where=%s order=%d db=%d N=%d lanes=%d pulses=%d\n', ...
    cases{c,1},where,compute_order(map),double_buffer,N,lanes,pulses);
end
end

function start=check_segment(vals,labels,map,k0,j1,j2,msg)
% Output vectors j1..j2 of the framing whose element 0 is labels(k0) must
% appear back to back in the valid output. Returns where the first starts.
N=numel(map); E=zeros(N,j2-j1+1);
for j=j1:j2, E(:,j-j1+1)=labels(k0+(j-1)*N+map(:)); end
start=0;
for i=1:numel(vals)-N+1
  if isequal(vals(i:i+N-1),E(:,1)), start=i; break; end
end
assert(start>0,'Reorder data mismatch (%s): vector %d not found',msg,j1);
got=vals(start:min(end,start+numel(E)-1));
assert(numel(got)==numel(E),'Reorder data mismatch (%s): output ends early',msg);
bad=sum(any(reshape(got,N,[])~=E,1));
assert(bad==0,'Reorder data mismatch (%s): %d/%d bad vectors',msg,bad,size(E,2));
end

function source(model,name,arithmetic,ports)
add_block('simulink/Sources/From Workspace',[model '/' name '_source'], ...
 'VariableName',name,'Interpolate','off','OutputAfterFinalValue','Holding final value','SampleTime','1');
if strcmp(arithmetic,'Boolean')
  add_block('xbsIndex_r4/Gateway In',[model '/' name],'gui_display_data_type','Boolean','arith_type','Boolean','period','1');
else
  add_block('xbsIndex_r4/Gateway In',[model '/' name],'gui_display_data_type','Fixed-point','arith_type',arithmetic,'n_bits','32','bin_pt','0','period','1');
end
add_line(model,[name '_source/1'],[name '/1']);
for p=ports, add_line(model,[name '/1'],sprintf('dut/%d',p)); end
end

function logtap(model,name,source)
block=[model '/log_' name]; add_block('xbsIndex_r4/Gateway Out',block);
add_line(model,source,['log_' name '/1']); p=get_param(block,'PortHandles');
set_param(p.Outport(1),'DataLogging','on','DataLoggingNameMode','Custom','DataLoggingName',name);
end

function v=values(logs,name)
v=double(logs.getElement(name).Values.Data(:));
end

function finish(model,original,work)
if bdIsLoaded(model), close_system(model,0); end
cd(original); if isfolder(work), rmdir(work,'s'); end
end

function attach_hub(model, work)
has_hub = (exist('vmchub_set_param', 'file') || exist('vmchub_set_param', 'builtin')) && ...
  (bdIsLoaded('vmcUtilities') || exist('vmcUtilities', 'file') == 4);
if has_hub
  load_system('vmcUtilities');
  hub = [model '/Vitis Model Composer Hub'];
  add_block('vmcUtilities/Vitis Model Composer Hub', hub);
  save_system(model, fullfile(work, [model '.slx']));
  vmchub_set_param(hub, model, 'SelectHardware', 'xczu48dr-ffvg1517-2-e');
else
  add_block('xbsIndex_r4/ System Generator', [model '/ System Generator']);
end
end
