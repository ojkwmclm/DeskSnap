"""Compile scope-restricted test adapters for the five restore strategies."""
from pathlib import Path
import subprocess as sp
import sys


root = Path(__file__).resolve().parents[2]
work = Path(sys.argv[1]).resolve()
cache = work / "cache"
base = sys.argv[2]
runner = (root / 'Tests/Integration/Runner.swift').read_text()
runner = runner[:runner.index('        for i in 1...loops')] + '''
        for _ in 0..<loops {
            let keys = api.snapshot(only:nil).filter{!$0.minimized}.map(\\.key)
            guard Set(keys) == expected else {throw CocoaError(.fileReadUnknown)}
            let hidden = HIDE
            try stable(true)
            let start = clock()
            let done = SHOW
            let response = clock()
            try stable(false)
            print("RESULT","MODE",args[1],keys.count,hidden.count,done.count,Int((response-start)*1000),Int((clock()-start)*1000))
            api.retainWindows([])
        }
    }
}
'''
for mode in 'ABCDE':
    folder = work / mode
    folder.mkdir(parents=True,exist_ok=True)
    old = mode in 'AB'
    files = []
    for name in ['WindowSwitch','AXWindows'] + ([] if old else ['WindowWatch']):
        rel = 'Sources/'+name+'.swift'
        src = sp.check_output(['git','-C',str(root),'show',base+':'+rel],text=True) if old else (root/rel).read_text()
        if name == 'AXWindows':
            if old:
                src = src.replace('    static let ignored','    var scope = Set<pid_t>()\n    static let ignored').replace('guard pid != getpid()', 'guard scope.contains(pid),pid != getpid()')
            if mode in 'CE':
                a = src.index('        let ownersBySize =')
                b = src.index('        return Dictionary',a)
                src = src[:a]+'''        let lanes = Dictionary(grouping:keys.enumerated().map { ($0.offset % WIDTH, $0.element) },by:{$0.0})
        let pairs:[(WindowKey,Outcome)] = parallel(Array(lanes.values)) { lane in
            lane.map { _,key in
                guard let window = self.savedElements[key],ProcessInfo.processInfo.systemUptime < deadline else {return (key,.failed)}
                return (key,self.apply(window,key:key,minimized:false))
            }
        }
'''.replace('WIDTH','max(1,keys.count)' if mode=='C' else '2')+src[b:]
                # The experimental parallel path is for restore only.
                original = (root/rel).read_text()
                start = original.index('    func set(')
                end = original.index('    private func apply')
                src = src.replace('    func set(',original[start:end]+'    func experimental(')
                if mode=='C':
                    src = src.replace('let limit = min(inputs.count,4)','let limit = inputs.count')
            assert 'guard scope.contains(pid)' in src
        path = folder/(name+'.swift')
        path.write_text(src)
        files.append(path)
    test = runner
    if old:
        start = test.index('            let current = api.inspect(controller.saved)')
        end = test.index('            throw CocoaError',start)
        test = test[:start] + '            print("FAIL state",hidden,last)\n' + test[end:]
        test = test.replace('        let controller = WindowSwitch(api)','')
    test = test.replace('HIDE','api.set(keys,minimized:true)')
    show = {'A':'api.restoreStack(keys,unchanged:{false})','B':'api.set(Array(keys.reversed()),minimized:false)',
            'D':'api.set(Array(keys.reversed()),minimized:false).filter{$0.value == .confirmed}'}.get(mode,
            'api.experimental(Array(keys.reversed()),minimized:false).filter{$0.value == .confirmed}')
    test = test.replace('SHOW',show).replace('MODE',mode)
    path = folder/'Compare.swift'
    path.write_text(test)
    sp.run(['swiftc','-O','-D','FIXTURE','-module-cache-path',str(cache),*files,path,'-o',work/('Compare'+mode)],check=True)
