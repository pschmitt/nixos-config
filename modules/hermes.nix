{ config, lib, ... }:
{
  options.services.hermes = {
    sshPublicKey = lib.mkOption {
      type = lib.types.str;
      default = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOuMa/MglO4MOXG9mALoFZQHnpe67vgP5wZGSOKGQs7/ hermes@nixos-config";
      description = ''
        Hermes agent's classic ed25519 SSH public key (see services/hermes.nix).
        Being replaced by `sshPostQuantumPublicKey`.
      '';
    };

    sshPostQuantumPublicKey = lib.mkOption {
      type = lib.types.str;
      default = "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAPgl0MeCgCtqfNG8P5ZeTpFUGaDdUbR4/8vR+rnbH14yKvdBKNgL4fMeu+BS2uYHCooqGdXVneRfH29tvUwBT6gon8DgPa/qCnURNHJJ0EKM3R8GvrV82N3nvfXpmEV7pE/vfzUS5LRSvzLPTy3blmPEgFTBW0oO604IlZbtlPd0GSMR6WIikdP4T5bNoUx4yomTI2+tMFMi/TTtQ59KViZkleYiEuQG/S5pUTpeYbDETPguMLQVVcJxvtooyKJivpSh8aPXhJZaBdziW6qSlzesw7x/V7LotmOYnYpEyVg/x0cqoJNzXgZBzFIXfwLWqMjrnphcmMOYFbR23AX/3xcl+OuTGV9PvZhFrJNM6Ah103H1fHqPl2v91xecR4uN6DRClvw53a7da0PbRelu/Nv9soKc4P3avEkh2wE+ut7DmPxJTv8szluge12XOyqlgOo3tOVTeloxjsjBIYRxkPflbQ8fFJqBwaLaLjEJ6borogRclDqL1kHGykytEPdkCYaQk1cxrOY3XL5tLu8fK99g4/nMObk+8TPLsvuHM2C2I47SSqKoVEBF8bxHGnjDncl5KKD5RmPzFaiS12oFHZn3Vnxr5pVqWl1SqgZ7ydTXNeeApE4nriBtFQxNBpYXzxqt/lmfsGQFqbdqvl3fyLXOAhi0rdk1k2cHcsF99SbTyjK0OhBnGkxAo0u0JYiXUTXpijQWA9qjHAplWZPusLIpW+BTewUfo+cxQtYxYBll9bvuDwPqxT3WJCz5JaOviMDXTHInCG3KfY8vQYOpSusi/9rLIo8HItvk+ypnQhkFAcIEvMCcHceCl+yHOHLMVWwSMUX0ecURAwkCjWfZatv9klzSkJQhoPH84jK7l7b/350ucdNonsrf8BaC5cAWabI32a3Wzgp0xj6po7Brc3a31gfYGoMbDDFWXFB/Wh3fe9uU56PzmonaLVe2BXxu35bLvt5ha0lv00M7pCsQw9k3LToeUjAjlSEte7pvP+Df2WJvZD3BiGjfSlTxgMIFkx788CKVbi2ZwU80Mrr/EAtIgZxytOdyoaDebq3eB/hUViEHEZzvaeeQ6k5AQuokJIrnWL0pyqqiFdwZp41tKiIfjqql2mOpSYHHGuxSwv+GaKz94nuHsM2Fsd56YkH9bdRAfjrm/3ooDIgctEfgZr9URUa9IcVxOjRw9/JbYoMy+WEogJdgxV5xzhFsL+/uyFqH2FVblphTR4xJVaOROQejKLy8w9Vs4304lciQ/ufoibxL7ZGDgCXCMS8Dnp5F0WABRV4zm1OykNu12BusKM80aF6rMwzH8+STX+1SIiridqih0zK2Se7xk398EBJiJc0JwT5Wns/49CkY6Qo3jRsuFxR9D9uXSV55u2ghVWSBaerUfZG3LBjQ2W1LygSC3pNzc/QRkhFazc39boksgINRuKWrSZsTs64LsWxg3PgiouLMe+MOQs8B9kayQt4qRROZNIfRvMycc7BzXbAN2KcCVa4xFKeamxxDpgvM5QP5LkywHbnMcqVbbJOuY7U819A7ZMYyAseJXDC/HCwwzPdrJn/rB/BC6n3oCcO8UUXGwUx/Bq37PHMLyvy740Y0rB/FuMKF6TWc3PF7BNsyzX3SQRwZjOAnZeuhym7prZRSE81/lR5IszvXy5/NBKY47rKKDriYY26Mv6R3XIKH40iqtItOYOuWMzFCSz4azeVGNoCcl7CPe7CxdZjDyBoBGjNRw27DE37tqQzPq/tcnA9B6u5npKzI8VqAwVdLBCPjQykODyKd8Ov2JVO0198tj hermes-pq@nixos-config";
      description = ''
        Hermes agent's hybrid post-quantum SSH public key (ssh-mldsa44-ed25519,
        private half: ssh/hermes/mldsa44-ed25519/privateKey in the rofl-10
        secrets). Shared so it is defined once and reused by every module that
        authorizes it: profiles/base/users/hermes.nix,
        profiles/base/users/nix-remote-builder.nix, and the same shared user
        module on fnuc.
      '';
    };

    sshPublicKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      default = [
        config.services.hermes.sshPostQuantumPublicKey
        config.services.hermes.sshPublicKey
      ];
      description = "Every SSH public key authorized for Hermes' accounts.";
    };
  };
}
