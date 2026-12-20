import { skip } from 'rxjs/operators';
import { ApiV3Filter } from 'core-app/shared/helpers/api-v3/api-v3-filter-builder';
import { BoardFiltersService } from './board-filters.service';

describe('BoardFiltersService#setTemporary', () => {
  const statusFilter:ApiV3Filter = { status: { operator: 'o', values: [] } };
  const savedAssignee:ApiV3Filter = { assignee: { operator: '=', values: ['5'] } };
  const pickRoy:ApiV3Filter = { assignee: { operator: '=', values: ['7'] } };
  const pickRoyOrReviews:ApiV3Filter = { assigneeOrReviewer: { operator: '=', values: ['7'] } };
  const assigneeKeys = ['assignee', 'assigneeOrReviewer'];

  let service:BoardFiltersService;

  beforeEach(() => {
    service = new BoardFiltersService();
    service.initialize([statusFilter, savedAssignee]);
  });

  it('overrides a persisted filter under the same key', () => {
    service.setTemporary('assignee', pickRoy);

    expect(service.current).toEqual([statusFilter, pickRoy]);
  });

  it('hides persisted filters under the replaced keys while set', () => {
    service.setTemporary('assigneeOrReviewer', pickRoyOrReviews, assigneeKeys);

    expect(service.current).toEqual([statusFilter, pickRoyOrReviews]);
  });

  it('swaps one temporary filter for another in a single update', () => {
    service.setTemporary('assignee', pickRoy, assigneeKeys);

    const emitted:ApiV3Filter[][] = [];
    // changes$() replays the current value first, so skip it.
    const subscription = service.filters.changes$().pipe(skip(1)).subscribe((filters) => emitted.push(filters!));
    service.setTemporary('assigneeOrReviewer', pickRoyOrReviews, assigneeKeys);
    subscription.unsubscribe();

    expect(emitted).toEqual([[statusFilter, pickRoyOrReviews]]);
    expect(service.temporaryFilters.value).toEqual([pickRoyOrReviews]);
  });

  it('brings the persisted filter back once the temporary filter is cleared', () => {
    service.setTemporary('assigneeOrReviewer', pickRoyOrReviews, assigneeKeys);
    service.setTemporary('assignee', null, assigneeKeys);

    expect(service.current).toEqual([statusFilter, savedAssignee]);
    expect(service.temporaryFilters.value).toEqual([]);
  });

  it('keeps hiding the replaced persisted filters when the persisted set changes', () => {
    service.setTemporary('assigneeOrReviewer', pickRoyOrReviews, assigneeKeys);
    service.updatePersisted([savedAssignee]);

    expect(service.current).toEqual([pickRoyOrReviews]);
  });
});
