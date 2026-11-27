package com.nfcwallet.tag;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/tags")
@RequiredArgsConstructor
public class TagController {

    private final TagService tagService;

    public record IssueRequest(@NotBlank String uid, @NotNull Long customerId, @NotNull Long deviceId) {}

    @PostMapping("/issue")
    public TagService.IssueResult issue(@Valid @RequestBody IssueRequest req) {
        return tagService.issue(req.uid(), req.customerId(), req.deviceId());
    }

    public record ReissueRequest(@NotBlank String oldUid, @NotBlank String newUid,
                                 @NotNull Long customerId, @NotNull Long deviceId) {}

    /**
     * Replace the customer's card: retires the old tag, links the new physical
     * UID to the same wallet and reactivates the wallet. Returns the snapshot
     * to write onto the new card.
     */
    @PostMapping("/reissue")
    public TagService.IssueResult reissue(@Valid @RequestBody ReissueRequest req) {
        return tagService.reissue(req.oldUid(), req.newUid(), req.customerId(), req.deviceId());
    }

    public record UidRequest(@NotBlank String uid) {}

    /** Retire a tag: frees the UID for reissue to another customer, freezes its wallet. */
    @PostMapping("/retire")
    public TagService.StatusResult retire(@Valid @RequestBody UidRequest req) {
        return tagService.retire(req.uid());
    }

    /** Mark a tag lost (customer report): wallet frozen, card data dead. */
    @PostMapping("/lost")
    public TagService.StatusResult markLost(@Valid @RequestBody UidRequest req) {
        return tagService.markLost(req.uid());
    }
}
