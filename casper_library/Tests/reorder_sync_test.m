function reorder_sync_test(map,double_buffer,stalls,varargin)
%REORDER_SYNC_TEST Frame-labelled data must survive repeated boundary syncs.
% Syncs sit on enabled samples. Cases: one-shot, every vector, every two
% vectors, sparse, the old order x length cadence, and a sync that moves the
% boundary (retime). Extra arguments are reorder mask parameter name/value
% pairs. Errors on any mismatch.
mask=struct('n_inputs','1','n_bits','32','map_latency','2','bram_latency','2', ...
  'fanout_latency','0','bram_map','on');
for k=1:2:numel(varargin), mask.(varargin{k})=varargin{k+1}; end
args=[fieldnames(mask) struct2cell(mask)]'; lanes=str2double(mask.n_inputs);
N=numel(map); work=tempname; mkdir(work); [~,name]=fileparts(work); model=['reorder_' name];
original=pwd; cleanup=onCleanup(@()finish(model,original,work)); %#ok<NASGU>
cd(work); load_system('xbsIndex_r4'); load_system('casper_library_reorder');
new_system(model); set_param(model,'Solver','FixedStepDiscrete','FixedStep','1');
attach_hub(model,work);
add_block('casper_library_reorder/reorder',[model '/dut']);
set_param([model '/dut'],'LinkStatus','inactive','map',mat2str(map), ...
 'double_buffer',num2str(double_buffer),args{:});
source(model,'si','Boolean',1); source(model,'en','Boolean',2); source(model,'data','Unsigned',3:2+lanes);
logtap(model,'so','dut/1'); logtap(model,'valid','dut/2');
for l=0:lanes-1, logtap(model,sprintf('out%d',l),sprintf('dut/%d',3+l)); end
if double_buffer, ord=2; else, ord=max(2,compute_order(map)); end
T=36*N+100; t=(0:T)'; en=ones(size(t));
if stalls, en(mod(t,7)==3 | mod(t,7)==4)=0; end
valid=find(en); count=cumsum(en)-1; first=2*N;
data=zeros(size(t)); active=count>=first;
data(active)=1000*(floor((count(active)-first)/N)+1)+mod(count(active)-first,N);
cases={'one_shot',0; 'per_vector',0:20; 'two_vectors',0:2:20; ...
 'sparse',[0 1 3 7 8 11 15]; 'old_cadence',0:ord:20; ...
 'retime',[0 1 3 (8:20)+3/N]};
for c=1:size(cases,1)
 si=zeros(size(t)); input_positions=first+N*cases{c,2}; si(valid(input_positions))=1;
 case_data=data; retime=strcmp(cases{c,1},'retime');
 if retime
   new_start=first+8*N+3; changed=count>=new_start;
   case_data(changed)=100000+1000*(floor((count(changed)-new_start)/N)+1)+mod(count(changed)-new_start,N);
 end
 sim_in=Simulink.SimulationInput(model);
 sim_in=sim_in.setVariable('si',[t si]); sim_in=sim_in.setVariable('en',[t en]);
 sim_in=sim_in.setVariable('data',[t case_data]);
 sim_in=sim_in.setModelParameter('SignalLogging','on','SignalLoggingName','logsout','StopTime',num2str(T));
 result=sim(sim_in); logs=result.logsout;
 % sync_out may stay high across output gaps: one marker per high run. The
 % first valid output at or after a run's last cycle is the last element of
 % the vector before the announced one.
 so=find(values(logs,'so')==1); so=so([diff(so)>1; true]);
 out=values(logs,'out0'); vo=find(values(logs,'valid')==1);
 for l=1:lanes-1
   other=values(logs,sprintf('out%d',l));
   assert(isequal(other(vo),out(vo)),'Lane %d differs from lane 0',l);
 end
 assert(numel(so)==numel(input_positions),'Sync count mismatch: %d outputs, %d inputs',numel(so),numel(input_positions));
 if retime, anchor=so(4); epoch=100; else, anchor=so(1); epoch=0; end
 all_valid=vo; vo=vo(find(vo>=anchor,1)+1:end); frames=floor(numel(vo)/N); vo=vo(1:frames*N);
 actual=reshape(out(vo),N,frames); expected=map(:)+1000*(epoch+(1:frames));
 assert(isequal(actual,expected),'Reorder data mismatch (%s, order=%d, db=%d, stalls=%d)', ...
   cases{c,1},ord,double_buffer,stalls);
 for k=1:numel(so)
   next=find(all_valid>=so(k),2); next=next(2:end);
   if retime && k>=4, frame=100+k-3; else, frame=cases{c,2}(k)+1; end
   assert(~isempty(next) && out(all_valid(next))==map(1)+1000*frame, ...
     'Sync/data alignment mismatch (%s)',cases{c,1});
 end
 fprintf('REORDER_SYNC_CASE %s PASS order=%d db=%d stalls=%d frames=%d pulses=%d\n', ...
  cases{c,1},ord,double_buffer,stalls,frames,numel(so));
end
fprintf('REORDER_SYNC_TEST_PASS order=%d db=%d stalls=%d lanes=%d\n',ord,double_buffer,stalls,lanes);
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
