import Foundation

enum HouseChecks {
    enum Problem: Error { case accepted, mismatch }

    static func rejects<T>(_ work: () throws -> T) throws {
        do { _ = try work() } catch { return }
        throw Problem.accepted
    }

    static func run() throws {
        let owner = HouseKeys(realm: "Sandbox")
        let content = HouseKeys.random()
        let founder = try owner.myself()
        let invite = HouseInvite(owner)
        let payload = try invite.seal(anchor: owner.anchor, keys: content)
        let grant = try HouseInvite(code: invite.code, realm: "Sandbox")
        let (member,ring) = try grant.open(payload, epoch: 1)
        let other = try member.myself()
        guard member.group == owner.group, member.auth != owner.auth,
              ring == content, grant.proof == invite.proof, grant.hash == invite.hash,
              !invite.code.contains(invite.proof), !invite.code.contains(owner.anchor.base64EncodedString()) else {
            throw Problem.mismatch
        }
        try rejects { try HouseInvite(code: invite.code, realm: "Production").open(payload, epoch: 1) }
        try rejects { try HouseInvite(owner).open(payload, epoch: 1) }
        try rejects { try HouseInvite(code: "OB1.bad.code", realm: "Sandbox") }
        try rejects { try grant.open(payload, epoch: 2) }
        func status(_ box: Data, _ epoch: Int) -> HouseState {
            HouseState(owner: owner.member, epoch: epoch, revision: 1, rotate: false,
                       members: [founder,other], box: box, until: 0, expires: 0, payer: nil, invited: false)
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        func permission(_ until: Int64, _ expires: Int64) -> Bool {
            HouseState(owner: owner.member, epoch: 1, revision: 1, rotate: false, members: [founder],
                       box: Data(), until: until, expires: expires, payer: nil, invited: false).exportAvailable
        }
        guard !permission(0,now + 60_000), permission(now + 60_000,now + 120_000),
              permission(now - 60_000,now + 60_000), !permission(now - 120_000,now - 60_000)
        else { throw Problem.mismatch }
        let memberWrap = try owner.wrap(content, for: other)
        let ownerWrap = try owner.wrap(content, for: founder)
        guard try member.unwrap(status(memberWrap,1)) == content, memberWrap != ownerWrap else { throw Problem.mismatch }
        try rejects { try member.unwrap(status(ownerWrap,1)) }
        try rejects { try owner.wrap(content, for: HouseMember(id: other.id, publicKey: founder.publicKey, tag: other.tag)) }
        let page = UUID()
        let id = owner.photoID(page)
        let image = Data("架空のテスト用紙".utf8)
        let full = try owner.seal(image,id:id,small:false,keys:content)
        let thumb = try owner.seal(image,id:id,small:true,keys:content)
        guard try member.open(full,id:id,by:owner.member,epoch:1,small:false,keys:ring) == image,
              try member.open(thumb,id:id,by:owner.member,epoch:1,small:true,keys:ring) == image,
              try owner.seal(image,id:id,small:false,keys:content) != full,
              full.count == image.count + 28, UUID(uuidString:id) != nil,
              owner.photoID(page) == id, member.photoID(page) != id else { throw Problem.mismatch }
        try rejects { try member.open(full,id:id,by:owner.member,epoch:1,small:true,keys:ring) }
        try rejects { try member.open(full,id:id,by:member.member,epoch:1,small:false,keys:ring) }
        try rejects { try member.open(full,id:member.photoID(page),by:owner.member,epoch:1,small:false,keys:ring) }
        var altered = full
        altered[12] ^= 1
        try rejects { try member.open(altered,id:id,by:owner.member,epoch:1,small:false,keys:ring) }
        let next = content + HouseKeys.random()
        let box = try owner.wrap(next, for: founder)
        let newImage = try owner.seal(image,id:id,small:false,keys:next)
        guard try owner.unwrap(status(box,2)) == next,
              try owner.open(full,id:id,by:owner.member,epoch:1,small:false,keys:next) == image else {
            throw Problem.mismatch
        }
        try rejects { try member.unwrap(status(box,2)) }
        try rejects { try member.open(newImage,id:id,by:owner.member,epoch:2,small:false,keys:ring) }
        var advanced = owner
        advanced.epoch = 2
        try rejects { try advanced.unwrap(status(ownerWrap,1)) }
        try recovery(owner, member, content)
        print("Family keys, invitations, image context, tamper rejection and member removal passed.")
    }

    static func recovery(_ owner: HouseKeys, _ deputy: HouseKeys, _ original: Data) throws {
        let ring = original + HouseKeys.random()
        var trusted = deputy
        trusted.epoch = 2
        let code = HouseInvite(trusted, recovery: true)
        let parsed = try HouseInvite(code: code.code, realm: owner.realm, recovery: true)
        try rejects { try HouseInvite(code: code.code, realm: owner.realm) }
        try rejects { try HouseInvite(code: HouseInvite(owner).code, realm: owner.realm, recovery: true) }
        try rejects { try code.seal(anchor: owner.anchor, keys: ring) }
        let request = try HouseRecoveryRequest(parsed)
        let stranger = try HouseRecoveryRequest(parsed)
        guard request.number.count == 8, request.number.allSatisfy(\.isNumber),
              request.candidate != stranger.candidate, code.hash == parsed.hash else { throw Problem.mismatch }
        let me = try trusted.myself()
        let people = [try owner.myself(), me]
        let end = Int64(Date().timeIntervalSince1970 * 1000) + 300_000
        let pending = HouseRecoveryStatus(hash: code.hash, end: end, candidate: request.candidate, approved: false)
        let current = HouseState(owner: owner.member, epoch: 2, revision: 7, rotate: false, members: people,
                                 box: try trusted.wrap(ring, for: me), until: end, expires: end,
                                 payer: owner.member, invited: false, deputy: deputy.member, recovery: pending)
        try rejects { try code.approve(request.candidate, number: "wrong", deputy: trusted, state: current, ring: ring) }
        try rejects { try code.approve(request.candidate, number: request.number, deputy: owner, state: current, ring: ring) }
        try rejects { try code.approve(stranger.candidate, number: request.number, deputy: trusted, state: current, ring: ring) }
        let box = try code.approve(request.candidate, number: request.number, deputy: trusted, state: current, ring: ring)
        guard box.count == 144 else { throw Problem.mismatch }
        let grant = HouseRecoveryGrant(owner: owner.member, epoch: 2, revision: 8, members: people, box: box)
        try rejects { try stranger.restore(grant) }
        try rejects { try request.restore(HouseRecoveryGrant(owner: deputy.member, epoch: 2, revision: 8, members: people, box: box)) }
        var changed = box
        changed[changed.count-1] ^= 1
        try rejects { try request.restore(HouseRecoveryGrant(owner: owner.member, epoch: 2, revision: 8, members: people, box: changed)) }
        let (new, boxes) = try request.restore(grant)
        guard new.member == owner.member, new.auth != owner.auth, new.secret != owner.secret,
              let ownerBox = Data(base64Encoded: boxes[new.member] ?? ""),
              let deputyBox = Data(base64Encoded: boxes[me.id] ?? "") else { throw Problem.mismatch }
        let updated = [try new.myself(),me]
        func restored(_ box: Data) -> HouseState {
            HouseState(owner: new.member, epoch: 3, revision: 9, rotate: false, members: updated,
                       box: box, until: end, expires: end, payer: new.member, invited: false)
        }
        let keys = try new.unwrap(restored(ownerBox))
        let previous = Data("練習用の案内".utf8)
        let id = owner.photoID(UUID())
        let sealed = try owner.seal(previous, id: id, small: false, keys: original)
        let future = try new.seal(previous, id: id, small: false, keys: keys)
        guard keys.starts(with: ring), keys.count == ring.count + 32,
              try trusted.unwrap(restored(deputyBox)) == keys,
              try new.open(sealed, id: id, by: owner.member, epoch: 1, small: false, keys: keys) == previous
        else { throw Problem.mismatch }
        try rejects { try owner.unwrap(restored(ownerBox)) }
        try rejects { try owner.open(future, id: id, by: owner.member, epoch: 3, small: false, keys: ring) }
        print("Deputy confirmation, recovery, old photo access and key rotation passed.")
    }
}
