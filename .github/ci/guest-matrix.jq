# A static matrix.include would add unselected jobs to small pull requests.
def suites: {
  smoke:          {device:true, smoke:true},
  native:         {device:true, https:true, native:true},
  "first-https":  {https:true},
  network:        {routing:true},
  services:       {services:true},
  efi:            {efi:true},
  boot:           {factory:true, boot:true},
  media:          {factory:true, media:"media-writes", probe:true},
  "media-checks": {factory:true, media:"media-checks"},
  install:        {factory:true, install:true}
};

# The EFI profiles have independent signed images. Direct boot profiles share
# provisioning and the direct loader. Clean builds keep one serial workspace.
def rows:
  . as $suite
  | (if . == "efi" then
      {suite:$suite, efi:true, profile:("base", "maintenance", "development")}
    elif . == "all" then
      (suites | add | del(.smoke)) + {suite:$suite, media:"media"}
    else
      (suites[.] // error("unknown guest suite: " + .)) + {suite:$suite}
    end)
  | .name = (if .profile and .profile != "base" then .suite + "-" + .profile else .suite end);

.rescue = (.suites | index("rescue") != null)
| .storage as $storage
| .matrix = {include: [.suites[] | select(. != "rescue") | rows
    | .reference = (.routing or .boot or .https or (.smoke and $storage))]}
| del(.suites)
| to_entries[] | "\(.key)=\(.value|tojson)"
